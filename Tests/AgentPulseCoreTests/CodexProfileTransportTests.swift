import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct CodexProfileTransportTests {
    @Test func subprocessReadsOnlyTheExplicitlySelectedHome() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let stub = root.appending(path: "codex")
        let script = #"""
        #!/bin/sh
        IFS= read -r initialize
        printf '%s\n' '{"id":1,"result":{}}'
        IFS= read -r initialized
        IFS= read -r request
        case "$CODEX_HOME" in
            synthetic-a) percent=91 ;;
            synthetic-b) percent=7 ;;
            *) percent=0 ;;
        esac
        printf '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":%s,"windowDurationMins":300}}}}\n' "$percent"
        """#
        try Data((script + "\n").utf8).write(to: stub)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let a = await CodexAppServer.fetch(codex: stub.path, home: "synthetic-a")
        let b = await CodexAppServer.fetch(codex: stub.path, home: "synthetic-b")
        let normal = await CodexAppServer.fetch(codex: stub.path, home: nil)
        #expect(a?.windows.first?.usedPercent == 91)
        #expect(b?.windows.first?.usedPercent == 7)
        #expect(normal?.windows.first?.usedPercent == 0)
        #expect(b?.windows.first?.kind == .fiveHour)
        #expect(b?.service == .codex)
    }
}
