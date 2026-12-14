import SwiftUI
import AppKit

/// 左侧设备栏。
struct DeviceSidebarView: View {
    @EnvironmentObject private var app: AppState
    var isCollapsed: Bool
    var onToggleCollapse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: isCollapsed ? Theme.sidebarCollapsedWidth : Theme.sidebarWidth)
        .background(Theme.panelBackground)
    }

    // MARK: - 头部

    @ViewBuilder
    private var header: some View {
        if isCollapsed {
            VStack(spacing: 6) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                Text("\(app.devices.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                Button {
                    Task { await app.refreshDevices(detailed: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .disabled(app.isScanningDevices)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        } else {
            HStack(spacing: 6) {
                Text("设备")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                Text("\(app.devices.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                Spacer(minLength: 0)
                if app.isScanningDevices {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await app.refreshDevices(detailed: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("重新扫描设备")
                .disabled(app.isScanningDevices)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    // MARK: - 列表

    @ViewBuilder
    private var content: some View {
        if app.devices.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(app.devices) { device in
                        if isCollapsed {
                            collapsedRow(device)
                        } else {
                            DeviceRow(device: device, isSelected: device.id == app.selectedDeviceID) {
                                app.selectDevice(device)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, isCollapsed ? 4 : 6)
            }
        }
    }

    private func collapsedRow(_ device: DeviceInfo) -> some View {
        Button {
            app.selectDevice(device)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: device.kind.symbolName)
                    .font(.system(size: 16))
                    .foregroundStyle(device.id == app.selectedDeviceID ? Theme.primaryText : Theme.secondaryText)
                    .frame(width: 44, height: 34)
                    .background(device.id == app.selectedDeviceID ? Color.accentColor.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                StatusDot(color: Theme.color(for: device.state), size: 7)
                    .padding(4)
            }
        }
        .buttonStyle(.plain)
        .help("\(device.kind.displayName) · \(device.displayModel)\n\(device.serial)")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isCollapsed {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.tertiaryText)
                Text("未检测到设备")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                Text(app.emptyDeviceExplanation)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if !app.usbHints.isEmpty {
                    Divider().padding(.vertical, 2)
                    ForEach(app.usbHints) { hint in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(hint.productName)")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.primaryText)
                            Text(hint.note)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if !app.scanMessages.isEmpty {
                    Divider().padding(.vertical, 2)
                    ForEach(Array(app.scanMessages.enumerated()), id: \.offset) { item in
                        Text(item.element)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                onToggleCollapse()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help(isCollapsed ? "展开设备栏" : "折叠设备栏")

            if !isCollapsed {
                Text("窗口较窄时自动折叠")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

/// 单台设备行。
private struct DeviceRow: View {
    var device: DeviceInfo
    var isSelected: Bool
    var onSelect: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: device.kind.symbolName)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(for: device.kind))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(device.displayModel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        StatusDot(color: Theme.color(for: device.state), size: 6)
                    }
                    Text("\(device.kind.displayName) · \(device.systemVersion)")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    Text(device.serial)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let warning = device.warning, device.state != .online {
                        Text(warning)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.color(for: device.state))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in isHovering = hovering }
        .help("\(device.displayModel)\n\(device.serial)\n\(device.statusSummary)")
    }

    private var background: Color {
        if isSelected { return Color.accentColor.opacity(0.16) }
        if isHovering { return Color(nsColor: .labelColor).opacity(0.05) }
        return Color.clear
    }
}
