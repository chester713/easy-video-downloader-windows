import AppKit
import SwiftUI

public final class AppDelegate: NSObject, NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        ProcessRunner.terminateAllActiveProcesses()
    }
}

public struct EasyVideoDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel: AppViewModel

    public init() {
        _viewModel = StateObject(wrappedValue: AppViewModel())
    }

    public var body: some Scene {
        WindowGroup("Easy Video Downloader") {
            ContentView()
                .environmentObject(viewModel)
                .preferredColorScheme(.light)
        }
        .defaultSize(width: 780, height: 860)
        .commands {
            CommandMenu("下载") {
                Button("获取视频") { viewModel.findVideo() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!viewModel.canFindVideo)

                Button("取消当前下载") { viewModel.cancelCurrentOperation() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!viewModel.isDownloading || viewModel.isCancelling)

                Divider()

                Button("检查工具更新") { viewModel.startToolUpdate(automatic: false) }
                    .disabled(!viewModel.setup.isReady || viewModel.isUpdatingTools || viewModel.isBusy)
            }
        }
    }
}
