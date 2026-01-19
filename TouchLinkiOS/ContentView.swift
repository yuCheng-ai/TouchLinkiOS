//
//  ContentView.swift
//  touchmymacforios
//
//  Created by dingshaoxiong on 2026/1/18.
//

import SwiftUI
import Network

struct ContentView: View {
    @StateObject private var touchManager = TouchManager()
    @AppStorage("sensitivity") private var sensitivity = 2.0
    @State private var showingIPAlert = false
    @State private var manualIP = ""
    
    var body: some View {
        VStack(spacing: 0) {
            StatusBarView(touchManager: touchManager, 
                         sensitivity: $sensitivity, 
                         showingIPAlert: $showingIPAlert)
            
            if !touchManager.isConnected && !touchManager.isBluetoothConnected {
                DiscoveryListView(touchManager: touchManager)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            
            ControlPadView(touchManager: touchManager, sensitivity: sensitivity)
                .padding()
            
            // BottomActionView 已移除
        }
        .animation(.default, value: touchManager.isConnected || touchManager.isBluetoothConnected)
        .edgesIgnoringSafeArea(.bottom)
        .alert("手动连接到 Mac", isPresented: $showingIPAlert) {
            TextField("输入 Mac 的 IP 地址", text: $manualIP)
                .keyboardType(.decimalPad)
            Button("连接") {
                touchManager.connectToIP(manualIP)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请在 Mac 菜单栏的“连接状态”中查看本机 IP。")
        }
    }
}

// MARK: - Subviews

struct StatusBarView: View {
    @ObservedObject var touchManager: TouchManager
    @Binding var sensitivity: Double
    @Binding var showingIPAlert: Bool
    
    var body: some View {
        HStack {
            StatusIndicator(touchManager: touchManager)
            
            Spacer()
            
            DiscoveryStatusView(touchManager: touchManager)
            
            Spacer()
            
            SettingsMenu(sensitivity: $sensitivity, 
                         showingIPAlert: $showingIPAlert, 
                         onRescan: { touchManager.startBrowsing() })
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }
}

struct StatusIndicator: View {
    @ObservedObject var touchManager: TouchManager
    
    var body: some View {
        HStack(spacing: 12) {
            // 网络状态
            HStack(spacing: 4) {
                Circle()
                    .fill(touchManager.isConnected ? Color.green : Color.gray.opacity(0.3))
                    .frame(width: 8, height: 8)
                Image(systemName: "wifi")
                    .font(.system(size: 10))
                Text(touchManager.isConnected ? "网络已连" : "网络断开")
                    .font(.system(size: 10, weight: .medium))
            }
            
            // 蓝牙状态
            HStack(spacing: 4) {
                Circle()
                    .fill(touchManager.isBluetoothConnected ? Color.blue : (touchManager.isBluetoothConnecting ? Color.orange : Color.gray.opacity(0.3)))
                    .frame(width: 8, height: 8)
                Image(systemName: "bolt.horizontal.fill")
                    .font(.system(size: 10))
                Text(touchManager.isBluetoothConnected ? "蓝牙已连" : (touchManager.isBluetoothConnecting ? "正在连接" : "蓝牙未连"))
                    .font(.system(size: 10, weight: .medium))
            }
        }
    }
}

struct DiscoveryStatusView: View {
    @ObservedObject var touchManager: TouchManager
    
    var body: some View {
        Group {
            if !touchManager.isConnected && !touchManager.isBluetoothConnected {
                if touchManager.isScanningSubnet {
                    VStack(alignment: .trailing, spacing: 2) {
                        ProgressView(value: touchManager.scanProgress)
                            .frame(width: 60)
                        Text("深度搜索 \(Int(touchManager.scanProgress * 100))%")
                            .font(.system(size: 8))
                            .foregroundColor(.secondary)
                    }
                } else if touchManager.isBrowsing {
                    HStack(spacing: 4) {
                        ProgressView().scaleEffect(0.6)
                        Text("正在搜索...").font(.caption2).foregroundColor(.secondary)
                    }
                } else if let error = touchManager.lastError {
                    Text(error.localizedDescription)
                        .font(.caption2)
                        .foregroundColor(.red)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct SettingsMenu: View {
    @Binding var sensitivity: Double
    @Binding var showingIPAlert: Bool
    var onRescan: () -> Void
    
    var body: some View {
        Menu {
            Button { showingIPAlert = true } label: {
                Label("手动输入 IP", systemImage: "keyboard")
            }
            
            Divider()
            
            Section("指针灵敏度") {
                ForEach([1.0, 1.5, 2.0, 2.5, 3.0, 4.0], id: \.self) { value in
                    Button { sensitivity = value } label: {
                        HStack {
                            Text("\(value, specifier: "%.1f")x")
                            if sensitivity == value { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            
            Divider()
            
            Button(action: onRescan) {
                Label("重新扫描网络", systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .imageScale(.medium)
        }
    }
}

struct DiscoveryListView: View {
    @ObservedObject var touchManager: TouchManager
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择要连接的 Mac")
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal)
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if touchManager.discoveredDevices.isEmpty {
                        Text("等待发现设备...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 20)
                            .frame(minWidth: 200)
                    } else {
                        ForEach(touchManager.discoveredDevices, id: \.self) { result in
                            DeviceCard(result: result) {
                                touchManager.connect(to: result.endpoint)
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical, 12)
        .background(Color(.systemGray6))
    }
}

struct DeviceCard: View {
    let result: NWBrowser.Result
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 24))
                if case let .service(name, _, _, _) = result.endpoint {
                    Text(name)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            .frame(width: 80, height: 70)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(12)
        }
    }
}

struct ControlPadView: View {
    @ObservedObject var touchManager: TouchManager
    let sensitivity: Double
    
    var body: some View {
        TouchPadRepresentable(touchManager: touchManager, sensitivity: sensitivity)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(20)
            .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 5)
    }
}

struct TouchPadRepresentable: UIViewRepresentable {
    let touchManager: TouchManager
    let sensitivity: Double
    
    func makeUIView(context: Context) -> TouchPadUIView {
        let view = TouchPadUIView()
        view.touchManager = touchManager
        view.sensitivity = sensitivity
        return view
    }
    
    func updateUIView(_ uiView: TouchPadUIView, context: Context) {
        uiView.sensitivity = sensitivity
    }
}

class TouchPadUIView: UIView {
    var touchManager: TouchManager?
    var sensitivity: Double = 2.0
    
    private var lastLocation: CGPoint?
    private let hapticGenerator = UIImpactFeedbackGenerator(style: .medium)
    
    // 惯性滚动相关
    private var displayLink: CADisplayLink?
    private var scrollVelocity: CGPoint = .zero
    private let friction: CGFloat = 0.92 // 摩擦系数
    
    // 三指手势相关
    private var touchStartTime: TimeInterval = 0
    private var startTouchPoint: CGPoint = .zero
    private var isThreeFingerGesture = false
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        hapticGenerator.prepare()
        setupDisplayLink()
    }
    
    private func setupDisplayLink() {
        displayLink = CADisplayLink(target: self, selector: #selector(updateInertia))
        displayLink?.add(to: .main, forMode: .common)
        displayLink?.isPaused = true
    }
    
    @objc private func updateInertia() {
        if abs(scrollVelocity.x) < 0.1 && abs(scrollVelocity.y) < 0.1 {
            displayLink?.isPaused = true
            scrollVelocity = .zero
            return
        }
        
        // 发送惯性滚动指令
        touchManager?.sendData(TouchData(action: .scroll, dx: Double(scrollVelocity.x), dy: Double(scrollVelocity.y), fingers: 2))
        
        // 应用摩擦力衰减
        scrollVelocity.x *= friction
        scrollVelocity.y *= friction
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func applyAcceleration(_ delta: CGFloat) -> CGFloat {
        let absDelta = abs(delta)
        let factor = 1.0 + (absDelta / 10.0)
        return delta * factor
    }
    
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let allTouches = event?.allTouches else { return }
        lastLocation = touches.first?.location(in: self)
        displayLink?.isPaused = true // 触摸开始时停止惯性
        
        if allTouches.count == 3 {
            isThreeFingerGesture = true
            startTouchPoint = lastLocation ?? .zero
            touchStartTime = ProcessInfo.processInfo.systemUptime
        }
    }
    
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let allTouches = event?.allTouches,
              let touch = touches.first,
              let lastLoc = lastLocation else { return }
        
        let currentLocation = touch.location(in: self)
        let rawDx = currentLocation.x - lastLoc.x
        let rawDy = currentLocation.y - lastLoc.y
        
        if allTouches.count == 1 {
            let dx = applyAcceleration(rawDx * sensitivity)
            let dy = applyAcceleration(rawDy * sensitivity)
            touchManager?.sendData(TouchData(action: .move, dx: dx, dy: dy, fingers: 1))
        } else if allTouches.count == 2 {
            // 计算即时速度用于惯性
            scrollVelocity = CGPoint(x: rawDx * 1.5, y: rawDy * 1.5)
            touchManager?.sendData(TouchData(action: .scroll, dx: Double(scrollVelocity.x), dy: Double(scrollVelocity.y), fingers: 2))
        }
        
        lastLocation = currentLocation
    }
    
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let allTouches = event?.allTouches else { return }
        
        if isThreeFingerGesture && allTouches.count == 3 {
            handleThreeFingerSwipe(endPoint: touches.first?.location(in: self) ?? .zero)
            isThreeFingerGesture = false
        } else if allTouches.count == 1 {
            if let touch = touches.first, touch.tapCount == 1 {
                hapticGenerator.impactOccurred()
                touchManager?.sendData(TouchData(action: .leftDown, dx: 0, dy: 0, fingers: 1))
                touchManager?.sendData(TouchData(action: .leftUp, dx: 0, dy: 0, fingers: 1))
            }
        } else if allTouches.count == 2 {
            // 开启惯性滚动
            if abs(scrollVelocity.x) > 2 || abs(scrollVelocity.y) > 2 {
                displayLink?.isPaused = false
            }
            
            if let touch = touches.first, touch.tapCount == 1 {
                hapticGenerator.impactOccurred(intensity: 0.8)
                touchManager?.sendData(TouchData(action: .rightClick, dx: 0, dy: 0, fingers: 2))
            }
        }
        
        lastLocation = nil
    }
    
    private func handleThreeFingerSwipe(endPoint: CGPoint) {
        let dx = endPoint.x - startTouchPoint.x
        let dy = endPoint.y - startTouchPoint.y
        let threshold: CGFloat = 30
        
        if abs(dx) > abs(dy) {
            if abs(dx) > threshold {
                touchManager?.sendData(TouchData(action: dx > 0 ? .swipeRight : .swipeLeft, dx: 0, dy: 0, fingers: 3))
                hapticGenerator.impactOccurred(intensity: 1.0)
            }
        } else {
            if abs(dy) > threshold {
                touchManager?.sendData(TouchData(action: dy > 0 ? .swipeDown : .swipeUp, dx: 0, dy: 0, fingers: 3))
                hapticGenerator.impactOccurred(intensity: 1.0)
            }
        }
    }
}

#Preview {
    ContentView()
}
