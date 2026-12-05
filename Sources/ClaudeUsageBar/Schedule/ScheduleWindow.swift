import AppKit
import ClaudeUsageCore
import SwiftUI

/// 새 예약을 만들 때 미리 채워 둘 값
struct ScheduleDraft: Equatable {
    var sessionId: String?
    var projectPath: String = ""
    var prompt: String = ""
    var trigger: ScheduleTriggerKind = .sessionReset
}

enum ScheduleTriggerKind: String, CaseIterable, Identifiable {
    case sessionReset, weeklyReset, time

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sessionReset: return String(localized: "Right after the session limit resets")
        case .weeklyReset: return String(localized: "Right after the weekly limit resets")
        case .time: return String(localized: "At a specific time")
        }
    }
}

extension ScheduledPrompt.Permission {
    var title: String {
        switch self {
        case .standard: return String(localized: "Skip anything that needs approval")
        case .acceptEdits: return String(localized: "Allow file edits")
        case .bypassPermissions: return String(localized: "Allow everything (careful)")
        }
    }
}

extension ScheduledPrompt {
    var triggerDescription: String {
        switch trigger {
        case .sessionReset:
            return repeats ? String(localized: "After every session reset") : String(localized: "After the next session reset")
        case .weeklyReset:
            return repeats ? String(localized: "After every weekly reset") : String(localized: "After the next weekly reset")
        case let .at(date):
            let locale = Formatters.appLocale
            if repeats {
                let time = date.formatted(.dateTime.locale(locale).hour().minute())
                return String(localized: "Every day at \(time)")
            }
            return date.formatted(.dateTime.locale(locale).month().day().weekday(.abbreviated).hour().minute())
        }
    }
}

// MARK: - List

struct ScheduleListView: View {
    @EnvironmentObject private var scheduler: PromptScheduler
    @State private var editing: ScheduledPrompt?
    @State private var creating = false
    @State private var now = Date()

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        KPage(title: String(localized: "Scheduled prompts"),
              subtitle: String(localized: "Send a prompt to Claude Code in a project when your usage limit resets, or at a time you choose.")) {
            KButton(title: String(localized: "New schedule"), symbol: "plus", style: .primary) { creating = true }
                .keyboardShortcut("n")
        } content: {
            KCard {
                KRow(title: String(localized: "After a reset, continue"),
                     detail: String(localized: "When a conversation you continued hits the limit again, Kongi schedules another continue for the next reset, until Claude finishes.")) {
                    ContinueRepeatPicker(segmented: true)
                }
            }
            if scheduler.prompts.isEmpty {
                KCard {
                    VStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock").font(.system(size: 30)).foregroundStyle(KongiTheme.secondary)
                        Text("No scheduled prompts yet").font(.system(size: 14, weight: .semibold))
                        Text("Tip: when you hit the session limit, the island offers to continue automatically after the reset.")
                            .font(.system(size: 12))
                            .foregroundStyle(KongiTheme.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
                }
            } else {
                KCard {
                    ForEach(Array(scheduler.prompts.enumerated()), id: \.element.id) { index, prompt in
                        if index > 0 { KDivider().padding(.vertical, 12) }
                        ScheduleRow(prompt: prompt, now: now) { editing = prompt }
                    }
                }
            }
        }
        .frame(minWidth: 480, minHeight: 380)
        .onReceive(clock) { now = $0 }
        .sheet(isPresented: $creating) {
            ScheduleEditor(existing: nil, draft: AppServices.shared.scheduleDraft) { creating = false }
        }
        .sheet(item: $editing) { prompt in
            ScheduleEditor(existing: prompt, draft: nil) { editing = nil }
        }
        .onReceive(AppServices.shared.$scheduleDraft) { draft in
            if draft != nil { creating = true }
        }
    }
}

private struct ScheduleRow: View {
    let prompt: ScheduledPrompt
    let now: Date
    let edit: () -> Void
    @EnvironmentObject private var scheduler: PromptScheduler

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(prompt.enabled && !prompt.finished ? KongiTheme.accent : KongiTheme.muted)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: prompt.projectName).font(.system(size: 14, weight: .semibold))
                    if prompt.sessionId != nil {
                        tag(String(localized: "This conversation"), color: KongiTheme.accent)
                    } else if prompt.continueConversation {
                        tag(String(localized: "Continues chat"), color: KongiTheme.secondary)
                    }
                }
                Text(verbatim: prompt.prompt)
                    .font(.system(size: 13))
                    .lineLimit(2)
                Text(verbatim: "\(prompt.triggerDescription) · \(prompt.permission.title)")
                    .font(.system(size: 11))
                    .foregroundStyle(KongiTheme.secondary)
                Text(status)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { prompt.enabled && !prompt.finished },
                    set: { scheduler.setEnabled($0, for: prompt.id) }
                ))
                .toggleStyle(KSwitchStyle())
                .labelsHidden()
                HStack(spacing: 6) {
                    if scheduler.running.contains(prompt.id) {
                        KIconButton(symbol: "stop.fill", help: String(localized: "Stop")) { scheduler.stop(prompt.id) }
                    } else {
                        KIconButton(symbol: "play.fill", help: String(localized: "Run now")) { scheduler.runNow(prompt.id) }
                    }
                    if let log = scheduler.logURL(for: prompt.id) {
                        KIconButton(symbol: "doc.text", help: String(localized: "Show output")) { NSWorkspace.shared.open(log) }
                    }
                    KIconButton(symbol: "pencil", help: String(localized: "Edit"), action: edit)
                    KIconButton(symbol: "trash", help: String(localized: "Delete"), destructive: true) { scheduler.delete(prompt.id) }
                }
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
    }

    private var icon: String {
        switch prompt.trigger {
        case .sessionReset, .weeklyReset: return prompt.repeats ? "arrow.clockwise.circle" : "clock.arrow.circlepath"
        case .at: return prompt.repeats ? "repeat.circle" : "calendar.circle"
        }
    }

    private var status: String {
        if scheduler.running.contains(prompt.id) { return String(localized: "Running…") }
        if let next = scheduler.nextRun(prompt) {
            return String(localized: "Next run: \(Formatters.scheduleTime(next, now: now))")
        }
        if let outcome = prompt.lastOutcome, prompt.finished || !prompt.enabled || prompt.repeats {
            switch outcome {
            case let .succeeded(summary): return summary.isEmpty ? String(localized: "Finished") : String(localized: "Finished: \(summary)")
            case let .failed(message): return String(localized: "Failed: \(message)")
            case .missed: return String(localized: "Missed (the Mac was asleep or offline)")
            }
        }
        if !prompt.enabled { return String(localized: "Paused") }
        switch prompt.trigger {
        case .sessionReset, .weeklyReset:
            return String(localized: "Waiting for a reset time (use Claude first, or check that the app is connected)")
        case .at:
            return ""
        }
    }

    private var statusColor: Color {
        if scheduler.running.contains(prompt.id) { return .orange }
        if case .failed = prompt.lastOutcome, prompt.finished || prompt.repeats { return .red }
        return .secondary
    }
}

// MARK: - Editor

private struct ScheduleEditor: View {
    let existing: ScheduledPrompt?
    let close: () -> Void

    @EnvironmentObject private var scheduler: PromptScheduler
    @EnvironmentObject private var agents: AgentStore
    @EnvironmentObject private var usage: UsageStore

    @State private var projectPath: String
    @State private var prompt: String
    @State private var triggerKind: ScheduleTriggerKind
    @State private var date: Date
    @State private var repeats: Bool
    @State private var continueConversation: Bool
    @State private var permission: ScheduledPrompt.Permission
    /// 빈 문자열 = Claude Code 기본값
    @State private var model: String
    @State private var effort: String
    /// 비어 있으면 폴더에서 새로 실행, 아니면 그 Claude Code 대화에 이어서 보냄
    @State private var targetSessionId: String

    init(existing: ScheduledPrompt?, draft: ScheduleDraft?, close: @escaping () -> Void) {
        self.existing = existing
        self.close = close
        _projectPath = State(initialValue: existing?.projectPath ?? draft?.projectPath ?? "")
        _prompt = State(initialValue: existing?.prompt ?? draft?.prompt ?? "")
        _repeats = State(initialValue: existing?.repeats ?? false)
        _continueConversation = State(initialValue: existing?.continueConversation ?? false)
        _permission = State(initialValue: existing?.permission ?? .acceptEdits)
        _model = State(initialValue: existing?.model ?? "")
        _effort = State(initialValue: existing?.effort ?? "")
        _targetSessionId = State(initialValue: existing?.sessionId ?? draft?.sessionId ?? "")
        switch existing?.trigger {
        case .weeklyReset:
            _triggerKind = State(initialValue: .weeklyReset)
            _date = State(initialValue: Date().addingTimeInterval(3600))
        case let .at(date):
            _triggerKind = State(initialValue: .time)
            _date = State(initialValue: date)
        case .sessionReset:
            _triggerKind = State(initialValue: .sessionReset)
            _date = State(initialValue: Date().addingTimeInterval(3600))
        case nil:
            _triggerKind = State(initialValue: draft?.trigger ?? .sessionReset)
            _date = State(initialValue: Date().addingTimeInterval(3600))
        }
    }

    private var recentProjects: [String] {
        var seen = Set<String>()
        let paths = agents.sessions.map(\.cwd) + scheduler.prompts.map(\.projectPath) + [projectPath]
        return paths.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 이어서 보낼 수 있는 대화: 진행 중인 세션 (편집 중인 예약의 세션은 끝났어도 포함)
    private var targetSessions: [AgentSession] {
        agents.sessions.filter { $0.state != .ended || $0.id == existing?.sessionId || $0.id == targetSessionId }
    }

    private var canSave: Bool {
        let hasTarget = !targetSessionId.isEmpty || !projectPath.isEmpty
        return hasTarget && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? String(localized: "New schedule") : String(localized: "Edit schedule"))
                .font(.system(size: 20, weight: .bold))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    KCard {
                        KRow(title: String(localized: "Send to"),
                             detail: targetSessionId.isEmpty ? nil : String(localized: "The prompt is typed into that conversation's terminal (Terminal, iTerm). If the terminal is closed, the same conversation is resumed with claude --resume.")) {
                            KMenu(selection: $targetSessionId, options: [("", String(localized: "A new run in a folder"))]
                                  + targetSessions.map { ($0.id, String(localized: "Conversation in \($0.projectName)")) })
                        }
                        if targetSessionId.isEmpty {
                            KDivider()
                            KRow(title: String(localized: "Project")) {
                                HStack(spacing: 8) {
                                    KMenu(selection: $projectPath, options: (projectPath.isEmpty ? [("", String(localized: "Choose a folder"))] : [])
                                          + recentProjects.map { ($0, ($0 as NSString).abbreviatingWithTildeInPath) })
                                    KIconButton(symbol: "folder", help: String(localized: "Choose folder…"), action: chooseFolder)
                                }
                            }
                            KDivider()
                            KToggleRow(title: String(localized: "Continue the last conversation in this folder"), isOn: $continueConversation)
                        }
                    }

                    KLabel(String(localized: "Prompt"))
                    TextEditor(text: $prompt)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .frame(height: 90)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(KongiTheme.line))

                    KLabel(String(localized: "When"))
                    KCard {
                        KRow(title: String(localized: "When"), detail: triggerKind == .time ? nil : resetHint) {
                            KMenu(selection: $triggerKind, options: ScheduleTriggerKind.allCases.map { ($0, $0.title) })
                        }
                        if triggerKind == .time {
                            KDivider()
                            KRow(title: String(localized: "Time")) {
                                DatePicker("", selection: $date).labelsHidden().datePickerStyle(.field)
                            }
                        }
                        KDivider()
                        KToggleRow(title: triggerKind == .time ? String(localized: "Repeat every day") : String(localized: "Repeat after every reset"), isOn: $repeats)
                    }

                    KLabel(String(localized: "How Claude runs"))
                    KCard {
                        KRow(title: String(localized: "Permissions"),
                             detail: String(localized: "Nobody is there to approve requests during a scheduled run, so choose what Claude may do on its own.")) {
                            KMenu(selection: $permission, options: ScheduledPrompt.Permission.allCases.map { ($0, $0.title) })
                        }
                        KDivider()
                        KRow(title: String(localized: "Model")) {
                            KMenu(selection: $model, options: [("", String(localized: "Claude Code default"))]
                                  + ["fable", "opus", "sonnet", "haiku"].map { ($0, $0.capitalized) })
                        }
                        KDivider()
                        KRow(title: String(localized: "Effort")) {
                            KMenu(selection: $effort, options: [("", String(localized: "Claude Code default"))]
                                  + ScheduledPrompt.effortLevels.map { ($0, $0) })
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Spacer()
                KButton(title: String(localized: "Cancel")) {
                    AppServices.shared.scheduleDraft = nil
                    close()
                }
                .keyboardShortcut(.cancelAction)
                KButton(title: existing == nil ? String(localized: "Schedule") : String(localized: "Save"), style: .primary) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.45)
            }
        }
        .padding(22)
        .frame(width: 560, height: 640)
        .background(KongiTheme.card)
    }

    private var resetHint: String {
        let kind: LimitKind = triggerKind == .weeklyReset ? .weekly : .session
        guard let resetsAt = usage.snapshot?.limit(kind)?.resetsAt else {
            return String(localized: "The reset time isn't known yet. It appears once you've used Claude in this window.")
        }
        let time = Formatters.scheduleTime(resetsAt, now: Date())
        return String(localized: "Next reset: \(time)")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        if panel.runModal() == .OK, let url = panel.url {
            projectPath = url.path
        }
    }

    /// "모든 작업 허용"은 지켜보는 사람 없이 Claude가 어떤 명령이든 실행할 수 있으므로 한 번 더 확인합니다.
    private func confirmBypass() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Allow everything without asking?")
        alert.informativeText = String(localized: "During this scheduled run, Claude can run any command and change or delete any file in this folder without asking. Only use this for projects you trust and have backed up.")
        alert.addButton(withTitle: String(localized: "Allow everything"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func save() {
        if permission == .bypassPermissions, existing?.permission != .bypassPermissions, !confirmBypass() { return }
        let trigger: ScheduledPrompt.Trigger
        switch triggerKind {
        case .sessionReset: trigger = .sessionReset
        case .weeklyReset: trigger = .weeklyReset
        case .time: trigger = .at(date)
        }
        var prompt = existing ?? ScheduledPrompt(projectPath: projectPath, prompt: "", trigger: trigger)
        if let session = agents.session(targetSessionId) {
            prompt.sessionId = session.id
            prompt.sessionContext = session.context
            prompt.projectPath = session.cwd
            prompt.continueConversation = true
        } else {
            prompt.sessionId = nil
            prompt.sessionContext = nil
            prompt.projectPath = projectPath
        }
        prompt.prompt = self.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        prompt.trigger = trigger
        prompt.repeats = repeats
        if prompt.sessionId == nil { prompt.continueConversation = continueConversation }
        prompt.permission = permission
        prompt.model = model.isEmpty ? nil : model
        prompt.effort = effort.isEmpty ? nil : effort
        prompt.enabled = true
        prompt.finished = false
        scheduler.save(prompt)
        AppServices.shared.scheduleDraft = nil
        close()
    }
}
