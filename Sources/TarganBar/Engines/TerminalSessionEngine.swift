//
//  TerminalSessionEngine.swift
//  TarganBar
//
//  Lazy-loaded embedded PTY terminal powered by SwiftTerm (MIT License).
//  Zero process & memory footprint until the user explicitly opens the Terminal tab.
//

import AppKit
import Darwin
import Foundation
import SwiftTerm
import SwiftUI

@MainActor
final class TerminalSessionEngine: ObservableObject {
    static let shared = TerminalSessionEngine()

    @Published private(set) var isSessionActive: Bool = false
    @Published private(set) var sessionVersion: Int = 0
    private(set) var terminalView: LocalProcessTerminalView?
    private var idleReclaimWorkItem: DispatchWorkItem?

    private init() {}

    func ensureTerminalView() -> LocalProcessTerminalView {
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil

        if let existing = terminalView {
            applyTheme(to: existing)
            return existing
        }

        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 620, height: 260))
        applyTheme(to: view)
        view.processDelegate = self

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shellName = URL(fileURLWithPath: shell).lastPathComponent
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        let envStrings = env.map { "\($0.key)=\($0.value)" }

        view.startProcess(
            executable: shell,
            args: ["-l"],
            environment: envStrings,
            execName: "-\(shellName)"
        )

        terminalView = view
        isSessionActive = true
        sessionVersion &+= 1
        return view
    }

    func clearScreen() {
        terminalView?.send(txt: "clear\n")
    }

    func restartSession() {
        terminateSession()
        _ = ensureTerminalView()
    }

    func terminateSession() {
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        if let view = terminalView {
            view.terminate()
        }
        terminalView = nil
        isSessionActive = false
    }

    func scheduleIdleReclaimIfClosed(isOpen: Bool) {
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        guard !isOpen, terminalView != nil else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self, !TarganStore.shared.isOpen else { return }
            self.terminateSession()
            malloc_zone_pressure_relief(nil, 0)
        }
        idleReclaimWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 120.0, execute: work)
    }

    private func applyTheme(to view: LocalProcessTerminalView) {
        view.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        view.nativeBackgroundColor = NSColor(calibratedRed: 0.03, green: 0.04, blue: 0.07, alpha: 0.96)
        view.nativeForegroundColor = NSColor(calibratedRed: 0.91, green: 0.95, blue: 1.0, alpha: 1.0)
        view.caretColor = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
        view.getTerminal().changeHistorySize(300)
    }
}

extension TerminalSessionEngine: LocalProcessTerminalViewDelegate {
    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor [weak self] in
            self?.terminalView = nil
            self?.isSessionActive = false
        }
    }
}

struct SwiftTermHostView: NSViewRepresentable {
    let sessionVersion: Int

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let termView = TerminalSessionEngine.shared.ensureTerminalView()
        termView.frame = container.bounds
        termView.autoresizingMask = [.width, .height]
        container.addSubview(termView)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let termView = TerminalSessionEngine.shared.ensureTerminalView()
        if nsView.subviews.first !== termView {
            nsView.subviews.forEach { $0.removeFromSuperview() }
            termView.frame = nsView.bounds
            termView.autoresizingMask = [.width, .height]
            nsView.addSubview(termView)
        }
    }
}
