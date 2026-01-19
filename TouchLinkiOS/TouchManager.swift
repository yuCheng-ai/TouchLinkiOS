import Foundation
import Network
import Combine
import CoreGraphics
import SwiftUI
import CoreBluetooth

// MARK: - Constants
struct BluetoothConfig {
    static let serviceUUID = CBUUID(string: "5D783857-4F54-4649-80B0-4050215F053E")
    static let characteristicUUID = CBUUID(string: "88077D3A-2549-4152-A9F6-4318F8C8A367")
}

/// 触摸数据结构
struct TouchData: Codable {
    enum Action: String, Codable {
        case move
        case scroll
        case leftDown
        case leftUp
        case rightClick
        case doubleClick
        case swipeLeft
        case swipeRight
        case swipeUp
        case swipeDown
    }
    
    let action: Action
    let dx: Double
    let dy: Double
    let fingers: Int
}

/// 错误类型
enum TouchError: LocalizedError {
    case privacyRestricted
    case connectionFailed(String)
    case discoveryFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .privacyRestricted: return "本地网络权限受限，请在设置中开启"
        case .connectionFailed(let msg): return "连接失败: \(msg)"
        case .discoveryFailed(let msg): return "搜索失败: \(msg)"
        }
    }
}

@MainActor
class TouchManager: NSObject, ObservableObject {
    // MARK: - Published Properties
    @Published var isConnected = false
    @Published var isBluetoothConnected = false
    @Published var isBluetoothConnecting = false
    @Published var discoveredDevices: [NWBrowser.Result] = []
    @Published var lastError: TouchError?
    @Published var isBrowsing = false
    @Published var scanProgress: Double = 0.0
    @Published var isScanningSubnet = false
    
    // MARK: - Private Properties
    private var connection: NWConnection?
    private var browser: NWBrowser?
    private var centralManager: CBCentralManager!
    private var discoveredPeripheral: CBPeripheral?
    private var touchCharacteristic: CBCharacteristic?
    
    private let queue = DispatchQueue(label: "com.touchlink.client", qos: .userInteractive)
    private let scanQueue = DispatchQueue(label: "com.touchlink.scanner", qos: .background)
    private var pendingScanConnections: [NWConnection] = []
    
    // MARK: - Initialization
    override init() {
        super.init()
        triggerPrivacyAlert()
        centralManager = CBCentralManager(delegate: self, queue: nil)
        startLifecycle()
    }
    
    private func startLifecycle() {
        // 1.5秒后启动 Bonjour 发现
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.startBrowsing()
            
            // 6秒后如果还没连上，启动子网扫描作为备选
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
                if !self.isConnected && !self.isScanningSubnet {
                    self.startSubnetScan()
                }
            }
        }
    }
    
    // MARK: - Discovery (Bonjour)
    func startBrowsing() {
        stopDiscovery()
        
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        
        let descriptor = NWBrowser.Descriptor.bonjour(type: "_touchlink._tcp", domain: "local.")
        let browser = NWBrowser(for: descriptor, using: parameters)
        self.browser = browser
        
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                let validResults = results.filter { result in
                    if case let .service(name, _, _, _) = result.endpoint {
                        return !name.isEmpty
                    }
                    return false
                }
                self?.discoveredDevices = Array(validResults)
                
                // 自动连接逻辑：仅在未连接且发现唯一有效设备时
                if self?.connection == nil, validResults.count == 1, let first = validResults.first {
                    self?.connect(to: first.endpoint)
                }
            }
        }
        
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.isBrowsing = true
                    self?.lastError = nil
                case .failed(let error):
                    self?.isBrowsing = false
                    self?.handleDiscoveryError(error)
                case .waiting(let error):
                    if (error as NSError).code == -65555 {
                        self?.isBrowsing = false
                        self?.lastError = .privacyRestricted
                    }
                default:
                    break
                }
            }
        }
        
        browser.start(queue: queue)
    }
    
    private func stopDiscovery() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }
    
    // MARK: - Subnet Scanning
    func startSubnetScan() {
        guard let localIP = NetworkUtils.getWiFiAddress(), !isScanningSubnet else { return }
        let components = localIP.components(separatedBy: ".")
        guard components.count == 4 else { return }
        
        let baseIP = components.dropLast().joined(separator: ".")
        isScanningSubnet = true
        scanProgress = 0
        
        let batchSize = 15 // 减小批大小以降低系统负担
        var currentIdx = 1
        
        func scanNextBatch() {
            guard isScanningSubnet && !isConnected && currentIdx <= 254 else {
                Task { @MainActor in self.isScanningSubnet = false }
                return
            }
            
            let group = DispatchGroup()
            let endIdx = min(currentIdx + batchSize, 255)
            
            for i in currentIdx..<endIdx {
                let targetIP = "\(baseIP).\(i)"
                if targetIP == localIP { continue }
                
                group.enter()
                let host = NWEndpoint.Host(targetIP)
                let port = NWEndpoint.Port(integerLiteral: 12345)
                let tempConn = NWConnection(to: .hostPort(host: host, port: port), using: .tcp)
                
                // 记录连接以便取消
                Task { @MainActor in
                    self.pendingScanConnections.append(tempConn)
                }
                
                tempConn.stateUpdateHandler = { [weak self] state in
                    if case .ready = state {
                        Task { @MainActor in
                            if let self = self, !self.isConnected {
                                self.connect(to: .hostPort(host: host, port: port))
                                self.stopSubnetScan()
                            }
                        }
                        tempConn.cancel()
                    }
                }
                
                tempConn.start(queue: scanQueue)
                
                // 超时自动取消
                scanQueue.asyncAfter(deadline: .now() + 0.8) {
                    tempConn.cancel()
                    group.leave()
                }
            }
            
            group.notify(queue: scanQueue) {
                currentIdx = endIdx
                Task { @MainActor in self.scanProgress = Double(currentIdx) / 254.0 }
                scanNextBatch()
            }
        }
        
        scanNextBatch()
    }
    
    func stopSubnetScan() {
        isScanningSubnet = false
        pendingScanConnections.forEach { $0.cancel() }
        pendingScanConnections.removeAll()
    }
    
    // MARK: - Connection
    func connect(to endpoint: NWEndpoint) {
        disconnect()
        
        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection
        
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.isConnected = true
                    self?.lastError = nil
                    self?.stopDiscovery()
                    self?.stopSubnetScan()
                case .failed(let error):
                    self?.isConnected = false
                    self?.lastError = .connectionFailed(error.localizedDescription)
                    self?.connection = nil
                case .cancelled:
                    self?.isConnected = false
                    self?.connection = nil
                default:
                    break
                }
            }
        }
        connection.start(queue: queue)
    }
    
    func disconnect() {
        connection?.cancel()
        connection = nil
        isConnected = false
    }
    
    func connectToIP(_ ip: String) {
        let host = NWEndpoint.Host(ip)
        let port = NWEndpoint.Port(integerLiteral: 12345)
        connect(to: .hostPort(host: host, port: port))
    }
    
    // MARK: - Data Transmission
    func sendData(_ data: TouchData) {
        guard let connection = connection, isConnected else {
            if isBluetoothConnected {
                sendBluetoothData(data)
            }
            return
        }
        
        do {
            let encoder = JSONEncoder()
            var jsonData = try encoder.encode(data)
            jsonData.append("\n".data(using: .utf8)!) // 使用换行符作为分隔符
            
            connection.send(content: jsonData, completion: .contentProcessed { error in
                if let error = error {
                    print("发送数据失败: \(error)")
                }
            })
        } catch {
            print("编码数据失败: \(error)")
        }
    }
    
    private func sendBluetoothData(_ data: TouchData) {
        guard let peripheral = discoveredPeripheral,
              let characteristic = touchCharacteristic else { return }
        
        do {
            let encoder = JSONEncoder()
            let jsonData = try encoder.encode(data)
            peripheral.writeValue(jsonData, for: characteristic, type: .withoutResponse)
        } catch {
            print("蓝牙发送失败: \(error)")
        }
    }
    
    // MARK: - Bluetooth Helpers
    func startBluetoothScan() {
        if centralManager.state == .poweredOn {
            centralManager.scanForPeripherals(withServices: [BluetoothConfig.serviceUUID], options: nil)
            print("蓝牙扫描已启动...")
        }
    }
    
    // MARK: - Helpers
    private func handleDiscoveryError(_ error: NWError) {
        let code = (error as NSError).code
        if code == -65555 {
            lastError = .privacyRestricted
        } else {
            lastError = .discoveryFailed(error.localizedDescription)
        }
    }
    
    private func triggerPrivacyAlert() {
        let connection = NWConnection(host: "255.255.255.255", port: 12345, using: .udp)
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            connection.cancel()
        }
    }
}

// MARK: - Bluetooth Delegates
extension TouchManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        print("蓝牙状态更新: \(central.state.rawValue)")
        switch central.state {
        case .poweredOn:
            print("蓝牙已开启，准备扫描...")
            startBluetoothScan()
        case .poweredOff:
            print("蓝牙已关闭")
            isBluetoothConnected = false
        case .unauthorized:
            print("蓝牙权限未授权")
        case .resetting:
            print("蓝牙重置中...")
        case .unsupported:
            print("此设备不支持蓝牙")
        default:
            print("蓝牙未知状态: \(central.state.rawValue)")
        }
    }
    
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? "未知设备"
        print("发现目标蓝牙设备: \(name) [RSSI: \(RSSI)]")
        self.discoveredPeripheral = peripheral
        self.isBluetoothConnecting = true
        central.connect(peripheral, options: nil)
        central.stopScan()
    }
    
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        print("蓝牙物理连接成功: \(peripheral.name ?? "未知")")
        peripheral.delegate = self
        print("正在发现所有服务以确保兼容性...")
        peripheral.discoverServices(nil) // 发现所有服务，避免过滤导致的问题
    }
    
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        print("蓝牙连接失败: \(error?.localizedDescription ?? "未知错误")")
        self.isBluetoothConnecting = false
        startBluetoothScan()
    }
    
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        print("蓝牙连接断开: \(error?.localizedDescription ?? "正常断开")")
        self.isBluetoothConnected = false
        self.isBluetoothConnecting = false
        self.discoveredPeripheral = nil
        self.touchCharacteristic = nil
        // 尝试重连
        startBluetoothScan()
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            print("发现服务失败: \(error.localizedDescription)")
            self.isBluetoothConnecting = false
            return
        }
        
        guard let services = peripheral.services else {
            print("未找到任何服务")
            self.isBluetoothConnecting = false
            return
        }
        
        print("发现 \(services.count) 个服务: \(services.map { $0.uuid.uuidString })")
        for service in services {
            if service.uuid == BluetoothConfig.serviceUUID {
                print("匹配到目标服务！正在发现特征...")
                peripheral.discoverCharacteristics(nil, for: service)
                return
            }
        }
        print("❌ 未发现匹配的 Service UUID")
        self.isBluetoothConnecting = false
    }
    
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error = error {
            print("发现特征失败: \(error.localizedDescription)")
            self.isBluetoothConnecting = false
            return
        }
        
        guard let characteristics = service.characteristics else {
            print("未找到任何特征")
            self.isBluetoothConnecting = false
            return
        }
        
        print("发现 \(characteristics.count) 个特征")
        for characteristic in characteristics {
            if characteristic.uuid == BluetoothConfig.characteristicUUID {
                print("✅ 蓝牙完全就绪！已连接到 Mac")
                self.touchCharacteristic = characteristic
                self.isBluetoothConnected = true
                self.isBluetoothConnecting = false
                return
            }
        }
        print("❌ 未发现匹配的 Characteristic UUID")
        self.isBluetoothConnecting = false
    }
}

// MARK: - Network Utilities
struct NetworkUtils {
    static func getWiFiAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            if interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                if String(cString: interface.ifa_name) == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count),
                                nil, socklen_t(0), NI_NUMERICHOST)
                    address = String(cString: hostname)
                }
            }
        }
        freeifaddrs(ifaddr)
        return address
    }
}
