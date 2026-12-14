import SwiftUI

/// 主界面：顶部工具链条 + 左侧设备栏 + 主操作区 + 底部安装栏。
struct ContentView: View {
    @EnvironmentObject private var app: AppState
    @State private var manualCollapsed = false

    var body: some View {
        GeometryReader { geometry in
            let isCollapsed = manualCollapsed || geometry.size.width < 1000
            VStack(spacing: 0) {
                ToolchainStatusBar()
                HStack(spacing: 0) {
                    DeviceSidebarView(isCollapsed: isCollapsed) {
                        manualCollapsed.toggle()
                    }
                    Divider()
                    MainPanelView()
                }
                InstallBarView()
            }
        }
        .frame(minWidth: Theme.minWindowWidth, minHeight: Theme.minWindowHeight)
        .background(Theme.windowBackground)
        .task {
            await app.bootstrap()
        }
        .sheet(isPresented: $app.isResultPresented) {
            ResultSheetView(result: app.lastInstallResult)
        }
    }
}

/// 主操作区：拖拽区 + 日志区。
struct MainPanelView: View {
    var body: some View {
        VStack(spacing: 10) {
            DropZoneView()
            LogConsoleView()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.windowBackground)
    }
}
