import Foundation

@MainActor private final class AuthoredVault {
    var bytes: Data?
    var reads = 0, writes = 0, removals = 0
    var readFails = false, writeFails = false, removeFails = false
    var deferredRead: (() async throws -> Data?)?
    var adapter: OwnerConnectionVault {
        OwnerConnectionVault(isAvailable: true, read: {
            self.reads += 1
            if self.readFails { throw OwnerConnectionVaultError.locked }
            return self.bytes
        }, write: {
            self.writes += 1
            if self.writeFails { throw OwnerConnectionVaultError.operationFailed }
            self.bytes = $0
        }, remove: {
            self.removals += 1
            if self.removeFails { throw OwnerConnectionVaultError.operationFailed }
            self.bytes = nil
        }, deferredRead: deferredRead)
    }
}

@MainActor private final class AuthoredDirectory {
    let companies: [ResearchCompany]
    var calls = 0, factories = 0, assistantWrites = 0
    var approvedOrigins: [String] = []
    var hold = false
    var failure = false
    var continuation: CheckedContinuation<[ResearchCompany], Error>?
    init(_ companies: [ResearchCompany]) { self.companies = companies }
    var loaders: OwnerResearchLoaders {
        OwnerResearchLoaders(companies: {
            self.calls += 1
            if self.hold { return try await withCheckedThrowingContinuation { self.continuation = $0 } }
            if self.failure { throw OwnerResearchError.authenticationRequired }
            return self.companies
        }, drafts: { _ in throw OwnerResearchError.offline }, draft: { _, _ in throw OwnerResearchError.offline },
        assistant: OwnerAssistantTransport(capabilities: { .init(questionsEnabled: true, researchEnabled: true) },
            submitQuestion: { _ in self.assistantWrites += 1; throw OwnerResearchError.offline },
            submitResearch: { _ in self.assistantWrites += 1; throw OwnerResearchError.offline },
            job: { _ in throw OwnerResearchError.offline }))
    }
}

@main struct OwnerConnectionVaultCheck {
    @MainActor static func main() async throws {
        let fixtureRoot = URL(fileURLWithPath: CommandLine.arguments[1])
        let response = try ResearchJSON.decoder.decode(OwnerCompaniesResponse.self, from: Data(contentsOf: fixtureRoot.appendingPathComponent("companies.json")))
        let companies = response.companies.map(\.researchCompany)
        let draft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: fixtureRoot.appendingPathComponent("draft.json")))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("authored-vault-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = "http://127.0.0.1:8788", remote = "https://owner.invalid:8443", other = "https://other.invalid"
        let token = String(repeating: "c", count: 64)
        var checks = 0, sequence = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func rejects(_ label: String, _ action: () throws -> Void) {
            do { try action(); preconditionFailure(label) }
            catch { check(!String(describing: error).contains(token), label + ": no credential in error") }
        }
        func settle() async { for _ in 0..<50 { await Task.yield() } }
        func payload(_ origin: String = remote) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["schema": "private-owner-session-v1", "address": origin, "session_token": token])
        }
        func make(_ vault: AuthoredVault?, _ directory: AuthoredDirectory) -> (OwnerResearchStore, ResearchFileStore) {
            sequence += 1
            let files = ResearchFileStore(directory: root.appendingPathComponent(String(sequence)))
            let value = OwnerResearchStore(files: files, factory: { address, _ in
                _ = try OwnerConnectionPolicy.baseURL(address: address)
                directory.factories += 1; return directory.loaders
            }, remoteFactory: { address, _, origin in
                _ = try OwnerConnectionPolicy.baseURL(address: address, allowedHTTPSOrigins: [origin])
                directory.factories += 1; directory.approvedOrigins.append(origin); return directory.loaders
            }, connectionVault: vault?.adapter)
            return (value, files)
        }

        let unavailableDirectory = AuthoredDirectory(companies)
        let (unavailable, _) = make(nil, unavailableDirectory)
        check(!unavailable.canRememberConnection && unavailable.connection == .disconnected && unavailableDirectory.calls == 0,
              "Legacy/synthetic Store constructors have unavailable vault and no startup network")
        await unavailable.loadRememberedConnection(); unavailable.forgetRememberedConnection()
        rejects("Unavailable retention never silently falls back") { try unavailable.connect(address: local, sessionToken: token, remember: true) }
        check(unavailableDirectory.factories == 0, "Unavailable Remember fails before connection construction")
        try unavailable.connect(address: local, sessionToken: token); await settle()
        check(unavailable.isConnected, "Default memory-only connection remains usable")

        let vault = AuthoredVault(), directory = AuthoredDirectory(companies)
        let (store, files) = make(vault, directory)
        check(vault.reads == 0 && vault.writes == 0 && vault.removals == 0 && directory.calls == 0,
              "Injected vault construction performs no storage or network I/O")
        directory.hold = true
        let choice = try OwnerConnectionImport(data: payload(remote + "/"))
        check(choice.requiresReview && vault.writes == 0 && directory.factories == 0, "Parsing remote import does not remember or connect")
        rejects("Raw import still cannot approve a remote origin") { try store.connect(imported: choice, remember: true) }
        try store.connectRemote(approved: choice, remember: true); await settle()
        check(vault.writes == 0 && store.connection == .connecting && directory.approvedOrigins == [remote],
              "Explicit origin approval and opt-in still wait for validated directory access before writing")
        directory.continuation?.resume(returning: companies); directory.continuation = nil; await settle()
        check(store.isConnected && vault.writes == 1 && store.rememberedConnectionOrigin == remote, "Verified opted-in connection remembers one canonical origin")
        let savedBytes = vault.bytes!
        let decoded = try JSONSerialization.jsonObject(with: savedBytes) as! [String: String]
        check(decoded == ["schema": "private-owner-session-v1", "address": remote, "session_token": token], "One bounded closed item carries only canonical connection fields")
        check(directory.assistantWrites == 0, "Connect never submits research or questions")
        try store.save(draft); try store.setAnchor("interpretation", for: draft.versionId)
        let savedResearch = try Data(contentsOf: files.url("owner-saved.json"))
        // The general owner fixture uses a synthetic free-form event; return
        // metadata deliberately accepts only SEC-shaped event identities.
        var readObject = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureRoot.appendingPathComponent("draft.json"))) as! [String: Any]
        readObject["event_id"] = "sec:" + draft.company.cik + ":0001045810-26-000001"
        let readDraft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: readObject))
        check(store.returnLedger.markRead(readDraft, origin: remote), "Authored SEC-shaped read marker is retained for Forget isolation check")
        let readMarkers = try Data(contentsOf: files.url(OwnerReturnLedger.filename))
        store.forgetRememberedConnection()
        check(vault.bytes == nil && store.isConnected && store.savedSnapshot(draft.versionId)?.anchor == "interpretation", "Forget removes only remembered credential, keeping live session and saved reading")
        check(try Data(contentsOf: files.url("owner-saved.json")) == savedResearch, "Forget never rewrites private saved research")
        check(try Data(contentsOf: files.url(OwnerReturnLedger.filename)) == readMarkers, "Forget leaves source/version read markers unchanged")

        // A fresh Store shares only the fake vault, not any memory connection.
        vault.bytes = savedBytes
        let readsAtRelaunch = vault.reads
        let returnDirectory = AuthoredDirectory(companies), (reopened, _) = make(vault, returnDirectory)
        check(reopened.connection == .disconnected && vault.reads == readsAtRelaunch && returnDirectory.calls == 0,
              "Relaunch does not read credential or reconnect automatically")
        await reopened.loadRememberedConnection()
        check(reopened.rememberedConnectionOrigin == remote && returnDirectory.calls == 0, "Connection screen can load exact origin without networking")
        let writesBeforeReconnect = vault.writes, removesBeforeReconnect = vault.removals
        try await reopened.reconnectRemembered(expectedOrigin: remote); await settle()
        check(reopened.isConnected && returnDirectory.approvedOrigins == [remote] && vault.writes == writesBeforeReconnect && vault.removals == removesBeforeReconnect,
              "Explicit remembered reconnect approves only displayed origin and preserves existing item")
        check(returnDirectory.assistantWrites == 0, "Remembered reconnect never submits paid actions")
        vault.bytes = try payload(other)
        let factoriesBeforeMismatch = returnDirectory.factories
        do {
            try await reopened.reconnectRemembered(expectedOrigin: remote)
            preconditionFailure("A changed vault origin needs fresh review")
        } catch OwnerResearchError.invalidConnection {
            checks += 1
        }
        check(returnDirectory.factories == factoriesBeforeMismatch && reopened.isConnected && reopened.rememberedConnectionOrigin == other,
              "Origin mismatch sends nothing and preserves current connection")

        // Failures and cancellation cannot persist a pending new credential.
        let heldVault = AuthoredVault(), heldDirectory = AuthoredDirectory(companies)
        heldVault.bytes = savedBytes; heldDirectory.hold = true
        let (held, _) = make(heldVault, heldDirectory)
        try held.connect(address: local, sessionToken: token, remember: true); await settle()
        held.cancelPendingConnectionRemembering() // The Done action revokes synchronously, before onDisappear.
        heldDirectory.continuation?.resume(returning: companies); heldDirectory.continuation = nil; await settle()
        check(held.isConnected && heldVault.writes == 0 && heldVault.removals == 0 && heldVault.bytes == savedBytes,
              "Done before authentication revokes opt-in without erasing previous credential")
        try held.connect(address: local, sessionToken: token); await settle()
        held.cancelPendingConnectionRemembering()
        heldDirectory.continuation?.resume(returning: companies); heldDirectory.continuation = nil; await settle()
        check(held.isConnected && heldVault.bytes == nil && heldVault.removals == 1,
              "Remember-off successful new connection forgets previous item even after form dismissal")
        heldVault.bytes = savedBytes
        try held.connect(address: local, sessionToken: token, remember: true); await settle()
        let cancelled = heldDirectory.continuation; heldDirectory.continuation = nil
        held.disconnect()
        let writesBeforeLate = heldVault.writes
        cancelled?.resume(returning: companies); await settle()
        check(held.connection == .disconnected && heldVault.writes == writesBeforeLate && heldVault.bytes == nil,
              "Disconnect cancels pending retention and late verified directory cannot recreate it")
        heldVault.bytes = savedBytes
        try held.connect(address: local, sessionToken: token, remember: true); await settle()
        let replaced = heldDirectory.continuation; heldDirectory.continuation = nil
        heldDirectory.hold = false
        try held.connect(address: "http://localhost:8790", sessionToken: token); await settle()
        let newSession = held.sessionID, writesAfterReplacement = heldVault.writes
        replaced?.resume(returning: companies); await settle()
        check(held.isConnected && held.sessionID == newSession && held.server == "http://localhost:8790" && heldVault.bytes == nil && heldVault.writes == writesAfterReplacement,
              "A late old connection cannot remember credentials after a verified new memory-only replacement")

        let failedVault = AuthoredVault(), failedDirectory = AuthoredDirectory(companies)
        failedVault.bytes = savedBytes; failedDirectory.failure = true
        let (failed, _) = make(failedVault, failedDirectory)
        try failed.connect(address: local, sessionToken: token, remember: true); await settle()
        check(!failed.isConnected && failedVault.writes == 0 && failedVault.removals == 0 && failedVault.bytes == savedBytes,
              "Failed authentication cannot write or delete remembered data")
        let invalidVault = AuthoredVault(), invalidDirectory = AuthoredDirectory(companies + companies)
        invalidVault.bytes = savedBytes
        let (invalidCatalog, _) = make(invalidVault, invalidDirectory)
        try invalidCatalog.connect(address: local, sessionToken: token, remember: true); await settle()
        check(!invalidCatalog.isConnected && invalidVault.writes == 0 && invalidVault.removals == 0 && invalidVault.bytes == savedBytes,
              "An unverified company directory cannot authorize credential persistence")
        failedDirectory.failure = false; failedVault.writeFails = true
        try failed.connect(address: local, sessionToken: token, remember: true); await settle()
        check(failed.isConnected && failed.rememberedConnectionWarning != nil && failedVault.bytes == savedBytes,
              "Failed retention remains session-only with honest visible warning and no fallback")
        let attemptsAfterFailure = failedVault.writes
        await settle(); check(failedVault.writes == attemptsAfterFailure, "Failed retention is never retried automatically")
        failedVault.removeFails = true
        failed.disconnect()
        check(failed.connection == .disconnected && failed.rememberedConnectionWarning != nil && failedVault.bytes == savedBytes,
              "Failed Forget still disconnects memory and reports that credential may remain")
        failedVault.removeFails = false; failed.forgetRememberedConnection()
        check(failedVault.bytes == nil && failed.rememberedConnectionWarning == nil, "Explicit Forget retry can remove the single item")

        failedVault.bytes = savedBytes; failedVault.readFails = true
        await failed.loadRememberedConnection()
        check(failed.rememberedConnectionWarning != nil && failed.rememberedConnectionOrigin == nil, "Locked/unreadable vault reports unavailable metadata without connecting")
        failedVault.readFails = false; await failed.loadRememberedConnection()
        check(failed.rememberedConnectionOrigin == remote && failed.rememberedConnectionWarning == nil, "Successful local reread clears stale read-error warning")
        let invalidValues = [Data("{\"schema\":\"future-owner-session-v99\"}".utf8), try payload("http://untrusted.invalid"), Data(repeating: 120, count: 4_097)]
        for bytes in invalidValues {
            failedVault.bytes = bytes; let writes = failedVault.writes, removals = failedVault.removals, calls = failedDirectory.calls
            await failed.loadRememberedConnection()
            check(failed.rememberedConnectionWarning != nil && failed.rememberedConnectionOrigin == nil && failedVault.bytes == bytes && failedVault.writes == writes && failedVault.removals == removals && failedDirectory.calls == calls,
                  "Malformed/newer/unsafe remembered payload is preserved without storage repair or networking")
        }
        let pendingVault = AuthoredVault(), pendingDirectory = AuthoredDirectory(companies)
        pendingVault.bytes = savedBytes
        var delayedStatus: CheckedContinuation<Data?, Never>?
        var delayedReads = 0
        pendingVault.deferredRead = {
            delayedReads += 1
            return await withCheckedContinuation { delayedStatus = $0 }
        }
        let (pending, _) = make(pendingVault, pendingDirectory)
        let firstRead = Task { await pending.loadRememberedConnection() }
        await settle()
        let secondRead = Task { await pending.loadRememberedConnection() }
        await settle()
        check(delayedReads == 1 && delayedStatus != nil && pendingVault.reads == 0 && pendingDirectory.calls == 0,
              "Concurrent screens share one suspending local status read")
        pending.forgetRememberedConnection()
        delayedStatus?.resume(returning: savedBytes)
        await firstRead.value
        await secondRead.value
        check(pending.rememberedConnectionOrigin == nil && pending.rememberedConnectionWarning == nil && pendingVault.bytes == nil,
              "A late status read cannot restore a forgotten connection")
        pendingVault.bytes = savedBytes
        delayedStatus = nil
        let delayedReconnect = Task { try await pending.reconnectRemembered(expectedOrigin: remote) }
        await settle()
        check(pending.isReadingRememberedConnection && delayedStatus != nil && pendingDirectory.factories == 0,
              "An explicit reconnect keeps the UI responsive and waits for the deferred read before using the credential")
        do {
            try await pending.reconnectRemembered(expectedOrigin: remote)
            preconditionFailure("Concurrent taps must not start another reconnect")
        } catch is CancellationError {
            check(delayedReads == 2, "A second tap does not start another local read")
        }
        pending.forgetRememberedConnection()
        delayedStatus?.resume(returning: savedBytes)
        do {
            try await delayedReconnect.value
            preconditionFailure("A forgotten item cannot start the pending connection")
        } catch is CancellationError {
            check(!pending.isReadingRememberedConnection && pendingDirectory.factories == 0 && pendingVault.bytes == nil,
                  "Forgetting during a deferred reconnect prevents all credential use")
        }
        pendingVault.bytes = savedBytes
        delayedStatus = nil
        let replacedReconnect = Task { try await pending.reconnectRemembered(expectedOrigin: remote) }
        await settle()
        check(pending.isReadingRememberedConnection && delayedStatus != nil,
              "A remembered reconnect can be pending when the reader chooses another connection")
        try pending.connect(address: local, sessionToken: token)
        await settle()
        let replacementSession = pending.sessionID
        delayedStatus?.resume(returning: savedBytes)
        do {
            try await replacedReconnect.value
            preconditionFailure("A replaced reconnect must not start another session")
        } catch is CancellationError {
            check(pending.isConnected && pending.sessionID == replacementSession && pending.server == local &&
                  pendingDirectory.factories == 1 && pendingDirectory.approvedOrigins.isEmpty,
                  "A late remembered credential cannot replace the newly approved connection")
        }
        let opaque = try OwnerConnectionImport(data: savedBytes).rememberingIntent()
        check(!String(describing: opaque).contains(token) && !String(reflecting: opaque).contains(token), "Pending remembered payload has redacted descriptions")
        opaque.discard(); rejects("Discarded pending opt-in cannot be stored") { try opaque.store(in: vault.adapter) }
        check(savedResearch.range(of: Data(token.utf8)) == nil, "Remembered bearer is absent from ordinary private saved research")
        vault.bytes = savedBytes
        let publicFiles = ResearchFileStore(directory: root.appendingPathComponent("public-reading"))
        let export = try ResearchFileStore.encoder.encode(ResearchReadingDataExport(exportedAt: .now, reading: ResearchLocalState()))
        check(export.range(of: Data(token.utf8)) == nil && export.range(of: Data(remote.utf8)) == nil,
              "Public reading-data export includes no private remembered connection")
        let vaultCounts = (vault.reads, vault.writes, vault.removals)
        try publicFiles.resetLocalReadingData()
        check(vault.bytes == savedBytes && vault.reads == vaultCounts.0 && vault.writes == vaultCounts.1 && vault.removals == vaultCounts.2,
              "Public reading reset never accesses or removes the separate remembered connection")
        print("PASS: \(checks) remembered-connection lifecycle checks; fake vault, authored data, no SecItem/network/model operations.")
    }
}
