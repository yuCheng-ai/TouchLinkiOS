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
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(.secondarySystemBackground))
                .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 5)
            
            VStack(spacing: 12) {
                Image(systemName: "hand.raised.slash")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                
                Text("功能已移除")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - UIKit TouchPad Implementation 已移除

#Preview {
    ContentView()
}
