import Foundation
import Testing
@testable import ClaudeUsageCore

@Suite struct EditPreviewTests {
    @Test func editReplacesFirstOrAll() {
        let original = "a = 1\nb = 1\n"
        let edit: JSONValue = .object(["old_string": .string("= 1"), "new_string": .string("= 2")])
        #expect(EditPreview.predictedContent(toolName: "Edit", input: edit, original: original) == "a = 2\nb = 1\n")
        let all: JSONValue = .object(["old_string": .string("= 1"), "new_string": .string("= 2"), "replace_all": .bool(true)])
        #expect(EditPreview.predictedContent(toolName: "Edit", input: all, original: original) == "a = 2\nb = 2\n")
        // 찾는 글자가 없으면 미리 보기를 만들지 않습니다.
        let missing: JSONValue = .object(["old_string": .string("zzz"), "new_string": .string("y")])
        #expect(EditPreview.predictedContent(toolName: "Edit", input: missing, original: original) == nil)
    }

    @Test func multiEditAndWrite() throws {
        let input: JSONValue = .object(["edits": .array([
            .object(["old_string": .string("one"), "new_string": .string("1")]),
            .object(["old_string": .string("two"), "new_string": .string("2")]),
        ])])
        #expect(EditPreview.predictedContent(toolName: "MultiEdit", input: input, original: "one two") == "1 2")
        let diff = try #require(EditPreview.diff(toolName: "Write", input: .object(["content": .string("x\ny\n")]), original: nil))
        #expect(diff.added == 2 && diff.removed == 0)
        #expect(EditPreview.diff(toolName: "Read", input: nil, original: "x") == nil)
    }

    @Test func limitsLongDiffs() {
        let new = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let limited = LineDiff.compute(old: nil, new: new).limited(maxLines: 30)
        #expect(limited.hunks.flatMap(\.lines).count == 30)
        #expect(limited.truncated)
        #expect(limited.added == 200)
    }
}

@Suite struct TranscriptReaderTests {
    @Test func contextTokensUsesLastAssistantUsage() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let lines = [
            #"{"type":"assistant","message":{"usage":{"input_tokens":5,"cache_read_input_tokens":100,"cache_creation_input_tokens":10}}}"#,
            #"{"type":"assistant","message":{"usage":{"input_tokens":2,"cache_read_input_tokens":153550,"cache_creation_input_tokens":823}}}"#,
            #"{"type":"user","message":{"content":"the word usage appears here"}}"#,
        ]
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(TranscriptReader.contextTokens(url) == 154_375)
        #expect(TranscriptReader.contextTokens(url.appendingPathExtension("missing")) == nil)
    }

    @Test func countsBackgroundTasksUntilTheirNotificationOrStop() throws {
        let url = try write([
            #"{"type":"assistant","timestamp":"2026-11-27T01:00:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_A","name":"Bash","input":{"command":"sleep 99","run_in_background":true}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_A","content":"Command running in background with ID: b1abc"}]}}"#,
            #"{"type":"assistant","timestamp":"2026-11-27T01:00:01.000Z","message":{"content":[{"type":"tool_use","id":"toolu_B","name":"Agent","input":{"prompt":"x","run_in_background":true}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_B","content":[{"type":"text","text":"Async agent launched. agentId: a9f00"}]}]}}"#,
            #"{"type":"assistant","timestamp":"2026-11-27T01:00:02.000Z","message":{"content":[{"type":"tool_use","id":"toolu_C","name":"Bash","input":{"command":"make","run_in_background":true}}]}}"#,
            #"{"type":"user","message":{"content":"<task-notification>\n<task-id>x</task-id>\n<tool-use-id>toolu_C</tool-use-id>\n<status>completed</status>"}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let since = Date(timeIntervalSince1970: 0)
        #expect(TranscriptReader.pendingBackgroundTasks(url, since: since) == 2)
        // 시작한 지 오래된 것(다시 켜기 전)은 세지 않음
        #expect(TranscriptReader.pendingBackgroundTasks(url, since: .distantFuture) == 0)
        // TaskStop으로 멈춘 에이전트는 끝난 것
        let stopped = try String(contentsOf: url, encoding: .utf8)
            + #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_D","name":"TaskStop","input":{"task_id":"a9f00"}}]}}"# + "\n"
        try stopped.write(to: url, atomically: true, encoding: .utf8)
        #expect(TranscriptReader.pendingBackgroundTasks(url, since: since) == 1)
    }

    func write(_ lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transcript-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func readsOnlyClaudesTextAndContinuesFromOffset() throws {
        let url = try write([
            #"{"type":"user","message":{"content":"hi"},"uuid":"u1"}"#,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-10-29T01:02:03.000Z","message":{"content":[{"type":"thinking","thinking":"x"}]}}"#,
            #"{"type":"assistant","uuid":"a2","timestamp":"2026-10-29T01:02:04.000Z","message":{"content":[{"type":"text","text":"Looking at the code."}]}}"#,
            #"{"type":"assistant","uuid":"a3","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent"}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let first = TranscriptReader.read(url, from: nil)
        #expect(first.messages.map(\.text) == ["hi", "Looking at the code."])
        #expect(first.messages.map(\.role) == [.user, .assistant])
        #expect(first.messages.last?.id == "a2")
        // 아무것도 안 늘었으면 빈 결과, 새 줄이 붙으면 그것만
        #expect(TranscriptReader.read(url, from: first.offset).messages.isEmpty)
        let handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data((#"{"type":"assistant","uuid":"a4","message":{"content":[{"type":"text","text":"Done."}]}}"# + "\n").utf8))
        try handle.close()
        #expect(TranscriptReader.read(url, from: first.offset).messages.map(\.text) == ["Done."])
    }

    @Test func keepsOnlyWhatTheUserTyped() throws {
        let url = try write([
            #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":"<ide_selection>code</ide_selection>"},{"type":"text","text":"Fix the bug<system-reminder>ignore</system-reminder>"}]}}"#,
            #"{"type":"user","uuid":"u2","isMeta":true,"message":{"content":"meta"}}"#,
            #"{"type":"user","uuid":"u3","message":{"content":[{"type":"tool_result","content":"x"}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(TranscriptReader.read(url, from: nil).messages.map(\.text) == ["Fix the bug"])
    }

    @Test func tellsWhetherTheTurnEnded() throws {
        let working = try write([
            #"{"type":"assistant","timestamp":"2026-10-29T05:29:46.000Z","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: working) }
        #expect(TranscriptReader.readWithTurn(working, from: nil).turn == .continuing)

        let ended = try write([
            #"{"type":"assistant","timestamp":"2026-10-29T05:29:46.000Z","message":{"stop_reason":"tool_use","content":[]}}"#,
            #"{"type":"assistant","timestamp":"2026-10-29T05:30:01.000Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}"#,
            #"{"type":"system","subtype":"x"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: ended) }
        guard case .ended? = TranscriptReader.readWithTurn(ended, from: nil).turn else {
            Issue.record("expected ended"); return
        }

        let stopped = try write([
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[]}}"#,
            #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: stopped) }
        guard case .interrupted? = TranscriptReader.readWithTurn(stopped, from: nil).turn else {
            Issue.record("expected interrupted"); return
        }
    }

    @Test func ignoresAPartialLastLine() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("partial-\(UUID().uuidString).jsonl")
        try Data(#"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"half"#.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let result = TranscriptReader.read(url, from: 0)
        #expect(result.messages.isEmpty)
        #expect(result.offset == 0)
    }
}

@Suite struct CodexTranscriptTests {
    @Test func readsCodexMessagesAndTurns() throws {
        let lines = [
            #"{"timestamp":"2026-11-11T04:31:11.333Z","type":"event_msg","payload":{"type":"user_message","message":"fix the build"}}"#,
            #"{"timestamp":"2026-11-11T04:31:12.000Z","type":"response_item","payload":{"type":"reasoning"}}"#,
            #"{"timestamp":"2026-11-11T04:31:14.588Z","type":"event_msg","payload":{"type":"agent_message","message":"Done.","phase":"final"}}"#,
            #"{"timestamp":"2026-11-11T04:33:44.153Z","type":"event_msg","payload":{"type":"task_complete"}}"#,
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("codex-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let result = TranscriptReader.readWithTurn(url, from: nil)
        #expect(result.messages.map(\.text) == ["fix the build", "Done."])
        #expect(result.messages.map(\.role) == [.user, .assistant])
        if case .ended = result.turn {} else { Issue.record("turn should be ended") }
        // 다시 읽어도 id가 같아야 중복되지 않습니다.
        #expect(TranscriptReader.readWithTurn(url, from: nil).messages.map(\.id) == result.messages.map(\.id))
    }

    @Test func tracksTheFileACodexPatchEdits() {
        let input: JSONValue = .object(["command": .string("*** Begin Patch\n*** Update File: src/a.swift\n@@\n-x\n+y\n*** End Patch")])
        #expect(ToolActivity.editedFilePath(toolName: "apply_patch", input: input) == "src/a.swift")
    }
}

@Suite struct BackgroundWorkTests {
    @Test func namesTheLastCommandOfAClaudeShell() {
        let command = #"/bin/zsh -c source /Users/demo/.claude/shell-snapshots/snapshot-zsh-1.sh 2>/dev/null || true && setopt NO_EXTENDED_GLOB 2>/dev/null || true && eval 'cd "/Users/demo/my app"; cp a b; zsh tests/redo.sh bell 2>&1 | grep -v "warning"' < /dev/null && pwd -P >| /tmp/claude-49e6-cwd"#
        #expect(BackgroundWork.label(fromShellCommand: command) == "zsh tests/redo.sh bell")
        let quoted = #"/bin/zsh -c source /x/.claude/shell-snapshots/s.sh && eval 'npm run dev -- --name '\''web'\''' < /dev/null && pwd -P >| /tmp/c"#
        #expect(BackgroundWork.label(fromShellCommand: quoted) == "npm run dev -- --name 'web'")
        #expect(BackgroundWork.label(fromShellCommand: "node /opt/homebrew/bin/pyright-langserver --stdio") == nil)
    }

    @Test func estimatesFromPastRunsAndCombines() {
        #expect(BackgroundWork.remaining(elapsed: 60, past: [300]) == 240)
        #expect(BackgroundWork.remaining(elapsed: 60, past: []) == nil)
        #expect(BackgroundWork.remaining(elapsed: 299, past: [300]) == nil)
        let all = BackgroundWork.overall([(elapsed: 120, remaining: 60), (elapsed: 600, remaining: 30)])
        #expect(all?.elapsed == 600 && all?.remaining == 60)
        #expect(BackgroundWork.overall([(elapsed: 120, remaining: 60), (elapsed: 10, remaining: nil)])?.remaining == nil)
        #expect(BackgroundWork.overall([]) == nil)
    }

    @Test func findsOnlyClaudeShellsUnderAProcess() {
        // 이 테스트 프로세스 아래에는 Claude 셸이 없습니다 (프로세스 목록 읽기가 멈추거나 죽지 않는지).
        #expect(BackgroundWork.jobs(under: getpid()).isEmpty)
    }
}

@Suite struct BackgroundProgressTests {
    @Test func readsProgressFromOutput() {
        #expect(BackgroundWork.progress(ofOutput: "Compiling\n[12/40] Linking foo\n") == 0.3)
        #expect(BackgroundWork.progress(ofOutput: "downloading 10%\rdownloading 25%\r") == 0.25)
        // 날짜·경로·끝난 것은 진행률이 아님
        #expect(BackgroundWork.progress(ofOutput: "saved to out/2026/11/report\n") == nil)
        #expect(BackgroundWork.progress(ofOutput: "== train\n{\"version\": \"20261112-204054\"}\n") == nil)
        #expect(BackgroundWork.progress(ofOutput: "[40/40] done\n") == nil)
    }

    @Test func estimatesFromProgressAndGroupsSimilarCommands() {
        #expect(BackgroundWork.remaining(elapsed: 60, fraction: 0.25) == 180)
        #expect(BackgroundWork.remaining(elapsed: 60, fraction: 0.01) == nil)
        #expect(BackgroundWork.historyKey("zsh tests/out/chart_v32/redo.sh bell") == BackgroundWork.historyKey("zsh tests/out/chart_v33/redo.sh bell"))
    }
}
