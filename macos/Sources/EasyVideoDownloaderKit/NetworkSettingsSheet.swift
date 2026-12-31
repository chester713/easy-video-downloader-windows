import AppKit
import SwiftUI

struct NetworkSettingsSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var modeDraft: ProxyMode = .system
    @State private var manualDraft = ""
    @State private var validationError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("网络与工具")
                .font(.system(size: 18, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                Text("网络代理")
                    .font(.system(size: 13, weight: .semibold))

                Picker("代理方式", selection: $modeDraft) {
                    ForEach(ProxyMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)

                Text(modeDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if modeDraft == .manual {
                    TextField("例如 http://127.0.0.1:8080", text: $manualDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                }

                if !validationError.isEmpty {
                    Text(validationError)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0x8E1B16))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("外部工具")
                    .font(.system(size: 13, weight: .semibold))
                VStack(spacing: 8) {
                    ForEach(viewModel.setup.items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Text(item.kind.displayName)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 58, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.isReady ? "\(item.versionLabel) · \(item.sourceLabel)" : item.sourceLabel)
                                    .font(.system(size: 12))
                                    .foregroundStyle(item.isReady ? EVDTheme.text : EVDTheme.muted)
                                if item.isReady {
                                    Text(item.path)
                                        .font(.system(size: 11))
                                        .foregroundStyle(EVDTheme.muted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(10)
                .background(Color(hex: 0xF5F7FA), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 12) {
                    Button("打开应用工具目录") {
                        try? FileManager.default.createDirectory(at: viewModel.toolsDirectoryURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(viewModel.toolsDirectoryURL)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.primary)

                    Button("重新检测工具") {
                        Task { await viewModel.refreshTools(allowAutoUpdate: false) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(EVDTheme.primary)
                    .disabled(viewModel.isBusy || viewModel.isUpdatingTools)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(EVDTheme.background)
        .foregroundStyle(EVDTheme.text)
        .onAppear {
            modeDraft = viewModel.settings.proxyMode
            manualDraft = viewModel.settings.proxyURLString
        }
        .onValueChange(modeDraft) { _ in
            validationError = ""
        }
    }

    private var modeDescription: String {
        switch modeDraft {
        case .system:
            return "读取 macOS「系统设置 → 网络 → 代理」配置，按目标地址解析代理（固定代理、例外列表，以及 PAC 自动配置脚本），解析结果同时传给 yt-dlp 和 FFmpeg 拉流；工具下载和缩略图直接使用系统代理。若 PAC 无法访问或解析超时，会回退到系统固定代理。一般情况选这项即可。"
        case .manual:
            return "使用下方填写的代理地址（支持 http、https、socks5、socks5h、socks4，端口 1–65535；省略端口时 HTTP 默认 8080、SOCKS 默认 1080）。纯 SOCKS 代理下 yt-dlp 走 SOCKS，FFmpeg 直接拉流不支持 SOCKS，涉及 HLS 拉流时建议改用代理软件的 HTTP 混合端口。"
        case .direct:
            return "不经过任何代理直接连接。即使系统设置里已开启代理，下载和 yt-dlp 也会绕过代理直连。"
        }
    }

    private func save() {
        if viewModel.updateProxy(mode: modeDraft, manualURL: manualDraft) {
            dismiss()
        } else {
            validationError = "请填写有效的代理地址（端口须为 1–65535），例如 http://127.0.0.1:8080 或 socks5://127.0.0.1:1080。"
        }
    }
}
