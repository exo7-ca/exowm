// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import AppKit
import ExoCore
import SwiftUI

/// The update window (DESIGN.md §6.12). Not a modal alert: exowm keeps managing windows while it's up.
@MainActor
final class UpdateWindow {
    enum Stage: Equatable {
        case checking
        case upToDate(String)
        /// `cannotInstall`: why this copy can't replace itself; the release page is offered instead.
        case available(Release, cannotInstall: String?)
        case installing(Release)
        /// `page`: where to download the release by hand.
        case failed(String, page: URL?)
    }

    @Observable
    final class Model {
        var stage = Stage.checking
    }

    private let model = Model()
    private let onInstall: (Release) -> Void
    private let onSkip: (Release) -> Void
    private lazy var window: NSWindow = makeWindow()

    init(onInstall: @escaping (Release) -> Void, onSkip: @escaping (Release) -> Void) {
        self.onInstall = onInstall
        self.onSkip = onSkip
    }

    var isVisible: Bool {
        window.isVisible
    }

    func show(_ stage: Stage) {
        model.stage = stage
        NSApp.activate()
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        window.close()
    }

    private func makeWindow() -> NSWindow {
        let view = UpdateView(
            model: model,
            install: { [weak self] in self?.onInstall($0) },
            skip: { [weak self] in
                self?.onSkip($0)
                self?.close()
            },
            openPage: { [weak self] in
                NSWorkspace.shared.open($0)
                self?.close()
            },
            close: { [weak self] in self?.close() }
        )
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = "Software Update"
        window.isReleasedWhenClosed = false
        return window
    }
}

private struct UpdateView: View {
    let model: UpdateWindow.Model
    let install: (Release) -> Void
    let skip: (Release) -> Void
    let openPage: (URL) -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 520)
    }

    @ViewBuilder
    private var content: some View {
        switch model.stage {
        case .checking:
            Text("Checking for updates…").font(.headline)
            ProgressView().progressViewStyle(.linear)
            buttons { Spacer(); Button("Cancel", action: close).keyboardShortcut(.cancelAction) }
        case let .upToDate(version):
            Text("exowm is up to date").font(.headline)
            Text("You have exowm \(version), the latest version.").foregroundStyle(.secondary)
            buttons { Spacer(); Button("OK", action: close).keyboardShortcut(.defaultAction) }
        case let .available(release, cannotInstall):
            Text("exowm \(release.version.description) is available").font(.headline)
            Text("You have exowm \(AppInfo.version).").foregroundStyle(.secondary)
            notes(release.notes)
            if let cannotInstall {
                Text(cannotInstall).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            buttons {
                Button("Skip This Version") { skip(release) }
                Spacer()
                Button("Later", action: close).keyboardShortcut(.cancelAction)
                if cannotInstall == nil {
                    Button("Install and Relaunch") { install(release) }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Open Release Page") { openPage(release.page) }.keyboardShortcut(.defaultAction)
                }
            }
        case let .installing(release):
            Text("Installing exowm \(release.version.description)…").font(.headline)
            Text("exowm restarts by itself once the update is in place.").foregroundStyle(.secondary)
            ProgressView().progressViewStyle(.linear)
        case let .failed(message, page):
            Text("Update problem").font(.headline)
            Text(message).fixedSize(horizontal: false, vertical: true)
            buttons {
                if let page {
                    Button("Open Release Page") { openPage(page) }
                }
                Spacer()
                Button("OK", action: close).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func notes(_ markdown: String) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let text = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        return ScrollView {
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(height: 180)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            content()
        }
        .padding(.top, 4)
    }
}
