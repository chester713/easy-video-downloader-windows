import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    if !viewModel.setup.isReady {
                        SetupCardView()
                    }
                    if viewModel.setup.isReady {
                        LinkCardView()
                    }

                    if !viewModel.message.isEmpty {
                        MessageBannerView()
                    }

                    if let video = viewModel.video, viewModel.setup.isReady {
                        VideoCardView(video: video)
                    }

                    if viewModel.isBusy {
                        ProgressCardView()
                    }

                    if viewModel.downloadCompleted {
                        DoneCardView()
                    }

                    Text("请只下载你有权保存的内容。不支持 DRM 保护或需要登录权限的受保护视频。")
                        .font(.system(size: 11))
                        .foregroundStyle(EVDTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 2)
                }
                .padding(20)
            }
            .background(EVDTheme.background)

            Divider()

            BottomBarView()
        }
        .background(EVDTheme.background)
        .foregroundStyle(EVDTheme.text)
        .task {
            viewModel.start()
        }
        .sheet(isPresented: $viewModel.showNetworkSettings) {
            NetworkSettingsSheet()
                .environmentObject(viewModel)
        }
    }
}

private struct SetupCardView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Text("一次性工具设置")
                    .font(.system(size: 18, weight: .semibold))
                Text(setupDescription)
                    .font(.system(size: 13))
                    .foregroundStyle(EVDTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("自动下载安装") { viewModel.installMissingTools() }
                        .buttonStyle(PrimaryButtonStyle())

                    Button("选择已有工具目录…") { viewModel.locateToolsManually() }
                        .buttonStyle(SecondaryButtonStyle())

                    Spacer()

                    Button("网络设置") { viewModel.showNetworkSettings = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(EVDTheme.primary)
                }
                .disabled(viewModel.isBusy || viewModel.isUpdatingTools)
            }
        }
    }

    private var setupDescription: String {
        let names = viewModel.setup.missingTools.map { $0.displayName }.joined(separator: "、")
        if viewModel.isCheckingTools {
            return "正在检查本机已安装的 yt-dlp、FFmpeg 和 Deno…"
        }
        return "下载视频需要 yt-dlp、FFmpeg 和 Deno（用于解析 YouTube）。当前还缺少：\(names)。自动安装会从官方来源下载并通过 SHA-256 校验后放到应用专属目录，不会修改系统 PATH；本机已有的工具会被直接复用并保持原样。"
    }
}

private struct LinkCardView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Text("视频链接")
                    .font(.system(size: 14, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("粘贴或输入以 https:// 开头的链接", text: $viewModel.urlText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.white)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(viewModel.canFindVideo ? EVDTheme.fieldBorder : EVDTheme.border, lineWidth: 1)
                                )
                        )
                        .disabled(!viewModel.canFindVideo)
                        .onSubmit { viewModel.findVideo() }

                    Button("粘贴") { viewModel.pasteAndFind() }
                        .buttonStyle(SecondaryButtonStyle())

                    Button("获取视频") { viewModel.findVideo() }
                        .buttonStyle(PrimaryButtonStyle(verticalPadding: 5))
                }
                .disabled(!viewModel.canFindVideo)
            }
        }
    }
}

private struct MessageBannerView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .medium))
                .padding(.top, 1)
            Text(viewModel.message)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: { viewModel.dismissMessage() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .opacity(0.65)
            .accessibilityLabel("关闭提示")
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(background)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(borderColor, lineWidth: 1)
                )
        )
    }

    private var iconName: String {
        switch viewModel.messageStyle {
        case .info: return "info.circle.fill"
        case .neutral: return "bubble.left.circle"
        case .error: return "exclamationmark.circle.fill"
        }
    }

    private var background: Color {
        switch viewModel.messageStyle {
        case .info: return Color(hex: 0xE8F1FA)
        case .neutral: return Color(hex: 0xEDF1F6)
        case .error: return Color(hex: 0xFCE9E8)
        }
    }

    private var foreground: Color {
        switch viewModel.messageStyle {
        case .info: return Color(hex: 0x0B3E6F)
        case .neutral: return Color(hex: 0x2F3B4C)
        case .error: return Color(hex: 0x8E1B16)
        }
    }

    private var borderColor: Color {
        switch viewModel.messageStyle {
        case .info: return Color(hex: 0xC8DCF0)
        case .neutral: return Color(hex: 0xD5DDE8)
        case .error: return Color(hex: 0xF2C8C5)
        }
    }
}

private struct VideoCardView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let video: VideoInfo

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                if !viewModel.playlistNotice.isEmpty {
                    Text(viewModel.playlistNotice)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0x2F3B4C))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0xEDF1F6), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack(alignment: .top, spacing: 14) {
                    ThumbnailImageView(
                        url: FormatLogic.thumbnailURL(for: video),
                        fallbackURLs: Array(FormatLogic.thumbnailCandidateURLs(for: video).dropFirst()),
                        proxy: viewModel.settings.proxyConfig
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        Text(video.title ?? "未命名视频")
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        let detail = [video.uploader, FormatLogic.formatDuration(video.duration)]
                            .compactMap { value -> String? in
                                guard let value, !value.isEmpty else { return nil }
                                return value
                            }
                            .joined(separator: "  ·  ")
                        if !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 13))
                                .foregroundStyle(EVDTheme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("清晰度")
                        .font(.system(size: 13, weight: .semibold))
                    Picker("清晰度", selection: $viewModel.selectedQualityID) {
                        ForEach(viewModel.qualityChoices) { choice in
                            Text(choice.label).tag(choice.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!viewModel.canDownload)
                    .onValueChange(viewModel.selectedQualityID) { _ in
                        viewModel.clearExactFormatSelection()
                    }
                }

                DisclosureGroup(isExpanded: $viewModel.exactFormatsExpanded) {
                    VStack(spacing: 4) {
                        ExactFormatHeaderView()
                        List(selection: $viewModel.selectedExactFormatID) {
                            ForEach(viewModel.exactFormats) { choice in
                                ExactFormatRowView(choice: choice)
                                    .tag(choice.id)
                                    .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                            }
                        }
                        .listStyle(.inset)
                        .frame(height: 190)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.white)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(EVDTheme.border, lineWidth: 1))
                        )
                        .disabled(!viewModel.canDownload)

                        if let selectedID = viewModel.selectedExactFormatID,
                           let selected = viewModel.exactFormats.first(where: { $0.id == selectedID }) {
                            HStack {
                                Text(selectedDetailText(selected))
                                    .font(.system(size: 11))
                                    .foregroundStyle(EVDTheme.muted)
                                Spacer()
                                Button("改用上方清晰度") { viewModel.clearExactFormatSelection() }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11))
                                    .foregroundStyle(EVDTheme.primary)
                            }
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("选择精确格式（高级）")
                        .font(.system(size: 13))
                        .foregroundStyle(EVDTheme.text)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("保存到")
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 10) {
                        Text(viewModel.settings.downloadDirectory)
                            .font(.system(size: 13))
                            .foregroundStyle(EVDTheme.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("更改…") { viewModel.chooseDownloadFolder() }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(!viewModel.canDownload)
                    }
                }

                Button(action: { viewModel.startDownload() }) {
                    Label("下载", systemImage: "arrow.down.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(verticalPadding: 11))
                .disabled(!viewModel.canDownload)
            }
        }
    }

    private func selectedDetailText(_ selected: FormatChoice) -> String {
        let spec = selected.resolution == "-" ? selected.container : "\(selected.resolution) · \(selected.container)"
        return "已选精确格式 #\(selected.formatId)：\(spec)"
    }
}

private struct EVDProgressBar: View {
    let percent: Double
    @State private var slide = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0xE6EBF0))
                if percent >= 0 {
                    let clamped = min(100, max(0, percent))
                    Capsule()
                        .fill(EVDTheme.primary)
                        .frame(width: max(8, geometry.size.width * clamped / 100))
                } else {
                    let barWidth = geometry.size.width * 0.34
                    Capsule()
                        .fill(EVDTheme.primary)
                        .frame(width: barWidth)
                        .offset(x: slide ? geometry.size.width - barWidth : 0)
                }
            }
        }
        .frame(height: 8)
        .frame(maxWidth: .infinity)
        .onAppear {
            guard percent < 0 else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                slide = true
            }
        }
    }
}

private struct ExactFormatHeaderView: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("类型").frame(width: 60, alignment: .leading)
            Text("分辨率").frame(width: 78, alignment: .leading)
            Text("FPS").frame(width: 36, alignment: .leading)
            Text("格式").frame(width: 40, alignment: .leading)
            Text("大小").frame(width: 66, alignment: .leading)
            Text("视频编码").frame(width: 92, alignment: .leading)
            Text("备注").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(EVDTheme.muted)
        .padding(.horizontal, 8)
    }
}

private struct ExactFormatRowView: View {
    let choice: FormatChoice

    var body: some View {
        HStack(spacing: 8) {
            Text(choice.typeLabel).frame(width: 60, alignment: .leading)
            Text(choice.resolution).frame(width: 78, alignment: .leading)
            Text(choice.fpsText).frame(width: 36, alignment: .leading)
            Text(choice.container).frame(width: 40, alignment: .leading)
            Text(choice.sizeText).frame(width: 66, alignment: .leading)
            Text(choice.videoCodec).lineLimit(1).frame(width: 92, alignment: .leading)
            Text(choice.note.isEmpty ? "-" : choice.note)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11))
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

private struct ProgressCardView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        CardContainer {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(viewModel.progressStatus.isEmpty ? "正在处理…" : viewModel.progressStatus)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)

                    EVDProgressBar(percent: viewModel.progressPercent)

                    if !viewModel.progressDetail.isEmpty {
                        Text(viewModel.progressDetail)
                            .font(.system(size: 12))
                            .foregroundStyle(EVDTheme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if viewModel.isDownloading {
                    Button(viewModel.isCancelling ? "取消中…" : "取消") {
                        viewModel.cancelCurrentOperation()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(viewModel.isCancelling)
                }
            }
        }
    }
}

private struct DoneCardView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("下载完成")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x0E5A2C))
                Text(displayText)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: 0x23693E))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("在 Finder 中显示") { viewModel.revealInFinder() }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: 0xE7F5EC))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color(hex: 0xA9D8B8), lineWidth: 1)
                )
        )
    }

    private var displayText: String {
        if !viewModel.lastFilePath.isEmpty {
            return URL(fileURLWithPath: viewModel.lastFilePath).lastPathComponent
        }
        return "已保存到 \(viewModel.settings.downloadDirectory)"
    }
}

private struct BottomBarView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 10) {
            Text(viewModel.toolStatusText)
                .font(.system(size: 12))
                .foregroundStyle(EVDTheme.muted)
                .lineLimit(1)
                .help(viewModel.toolStatusDetail)
            if viewModel.isUpdatingTools {
                ProgressView()
                    .controlSize(.small)
            }

            Spacer(minLength: 8)

            Toggle(
                "自动更新工具",
                isOn: Binding(
                    get: { viewModel.preferences.autoUpdateTools },
                    set: { viewModel.setAutoUpdateTools($0) }
                )
            )
            .toggleStyle(.checkbox)
            .tint(EVDTheme.primary)
            .font(.system(size: 12))
            .disabled(viewModel.isUpdatingTools || viewModel.isBusy)

            Button("网络设置") { viewModel.showNetworkSettings = true }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(EVDTheme.primary)

            Button(viewModel.isUpdatingTools ? "检查中…" : "检查更新") {
                viewModel.startToolUpdate(automatic: false)
            }
            .buttonStyle(SecondaryButtonStyle())
            .font(.system(size: 12))
            .disabled(!viewModel.setup.isReady || viewModel.isUpdatingTools || viewModel.isBusy)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.white)
    }
}

struct ThumbnailImageView: View {
    let url: URL?
    var fallbackURLs: [URL] = []
    let proxy: ProxyConfig
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color(hex: 0xE6EBF0)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(Color(hex: 0x8A97A5))
            }
        }
        .frame(width: 176, height: 99)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: "\(fallbackURLs.map(\.absoluteString).joined(separator: ","))|\(url?.absoluteString ?? "")|\(proxy.mode.rawValue)|\(proxy.manualURL)") {
            image = await ThumbnailLoader.loadImage(url: url, fallbackURLs: fallbackURLs, proxy: proxy)
        }
    }
}
