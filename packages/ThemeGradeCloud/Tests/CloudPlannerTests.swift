import Foundation
import XCTest
import ThemeGradeContracts
@testable import ThemeGradeCloud

@MainActor
final class CloudPlannerTests: XCTestCase {
    func testProbeUsesSyntheticVisionAndExactlyOneAllowlistedTool() async throws {
        let mock = HTTPFixture([.valid])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let configuration = try configuration()
        let verified = try await planner.probe(configuration: configuration, policy: permitted)
        XCTAssertEqual(verified.configuredModelID, configuration.modelID)
        XCTAssertEqual(verified.resolvedModelID, "claude-fixture-frozen")
        let requests = await mock.recorded()
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url, AnthropicPlanner.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), FixtureCredentials.fixtureKey)
        let body = try CanonicalJSON.decode(JSONValue.self, from: try XCTUnwrap(request.httpBody))
        let tools = try XCTUnwrap(body["tools"]?.arrayValue)
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools[0]["name"], .string("propose_grade"))
        XCTAssertEqual(body["tool_choice"]?["type"], .string("auto"))
        XCTAssertNil(body["tool_choice"]?["name"])
        XCTAssertEqual(body["tool_choice"]?["disable_parallel_tool_use"], .bool(true))
        let blocks = try XCTUnwrap(body["messages"]?.arrayValue?.first?["content"]?.arrayValue)
        XCTAssertEqual(blocks.filter { $0["type"] == .string("image") }.count, 1)
        XCTAssertFalse(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains(FixtureCredentials.fixtureKey))
    }

    func testRateLimitRetriesOnceWithSameModelAndFrozenContext() async throws {
        let mock = HTTPFixture([.valid, .status(429, retryAfter: "0"), .valid])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let configuration = try configuration()
        let capability = try await planner.probe(configuration: configuration, policy: permitted)
        let snapshot = try snapshot()
        let proposed = try await planner.propose(
            snapshot: snapshot, configuration: configuration, capability: capability, policy: permitted,
            validate: { value in
                guard value["status"] == .string("no_change") else { throw CloudPlannerError.invalidProposal }
            }
        )
        XCTAssertEqual(proposed.proposal["planner_identity"]?["model_id"], .string("claude-fixture-frozen"))
        XCTAssertEqual(proposed.proposal["planner_identity"]?["is_mock"], .bool(false))
        XCTAssertEqual(proposed.providerRequestID, "req_fixture")
        XCTAssertTrue(ContentDigest.isValid(proposed.responseSHA256))
        XCTAssertEqual(proposed.inputTokens, 45)
        let requests = await mock.recorded()
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[1].httpBody, requests[2].httpBody)
    }

    func testDisclosureKeepsExplicitSourcesAndReferencesAndWholeSameThemePairs() throws {
        let snapshot = try snapshot(includeMaximumImages: true)
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: HTTPFixture([]))
        let disclosure = try planner.disclosure(snapshot: snapshot, configuration: configuration())
        XCTAssertEqual(disclosure.images.count, 13)
        XCTAssertEqual(disclosure.images.filter { $0.category == "source_frame" }.count, 8)
        XCTAssertEqual(disclosure.images.filter { $0.category == "manual_reference" }.count, 3)
        XCTAssertEqual(disclosure.images.filter { $0.category == "example_original" }.count, 1)
        XCTAssertEqual(disclosure.images.filter { $0.category == "example_approved_result" }.count, 1)
        XCTAssertEqual(disclosure.includedExampleIDs, Array(snapshot.rankedExamples.prefix(1)).map(\.exampleID))
        XCTAssertEqual(disclosure.omittedExampleIDs, Array(snapshot.rankedExamples.dropFirst()).map(\.exampleID))
        XCTAssertTrue(ContentDigest.isValid(disclosure.contextDigest))
    }

    func testVideoDisclosureBindsExactlyTheAuthorizedFrameTimes() throws {
        let base = try snapshot()
        let start = try RationalTime(ticks: 43, timescale: 24)
        let middle = try RationalTime(ticks: 45, timescale: 24)
        let end = try RationalTime(ticks: 46, timescale: 24)
        let range = try RationalRange(start: start, end: end)
        let digest = ContentDigest.sha256(Data("synthetic video fixture".utf8))
        let frames = try [start, middle].map { try CloudProxyImage.syntheticProbe(sourceTime: $0) }
        let scoped = try CloudPlanningSnapshot(scope: base.scope, instruction: base.instruction, requestedScope: .shot,
                                               recipe: base.recipe, sourceRange: range, representativeFrames: frames,
                                               sourceSHA256: digest, userFeedbackID: UUIDv7.make())
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: HTTPFixture([]))
        let disclosure = try planner.disclosure(snapshot: scoped, configuration: configuration())
        XCTAssertEqual(disclosure.images.compactMap(\.sourceTime), [start, middle])
        XCTAssertThrowsError(try CloudPlanningSnapshot(
            scope: base.scope, instruction: base.instruction, requestedScope: .shot, recipe: base.recipe,
            sourceRange: range, representativeFrames: [CloudProxyImage.syntheticProbe(sourceTime: end)],
            sourceSHA256: digest, userFeedbackID: UUIDv7.make()
        ))
    }

    func testRegionProposalRequiresTheExactReviewedTargetAndRejectsScopeEscalation() async throws {
        let base = try snapshot().scope
        let start = try RationalTime(ticks: 23, timescale: 1000)
        let range = try RationalRange(start: start, end: RationalTime(ticks: 63, timescale: 1000))
        let digest = ContentDigest.sha256(Data("reviewed mask".utf8))
        let layerID = UUIDv7.make()
        let target = try RegionPlanningTarget(regionID: UUIDv7.make(), label: "Jacket", maskTrackID: UUIDv7.make(),
            maskRevisionDigest: digest, sourceRange: range, editableLayerIDs: [], newLayerID: layerID,
            baselineGradeVersionID: base.baseGradeVersionID)
        let scope = try CloudProposalScope(contextID: base.contextID, projectID: base.projectID,
            projectRevision: base.projectRevision, sourceAssetID: base.sourceAssetID, clipInstanceID: base.clipInstanceID,
            clipMappingVersionID: base.clipMappingVersionID, baseGradeVersionID: base.baseGradeVersionID,
            themeID: base.themeID, themeVersionID: base.themeVersionID, proposalID: base.proposalID,
            candidateIDs: base.candidateIDs, regionTarget: target)
        let recipe = RecipeV1(sourceAssetID: scope.sourceAssetID, clipInstanceID: scope.clipInstanceID, inputProfileID: .rec709)
        let scoped = try CloudPlanningSnapshot(scope: scope, instruction: "Brighten the jacket.", requestedScope: .region,
            recipe: recipe, sourceRange: range, representativeFrames: [CloudProxyImage.syntheticProbe(sourceTime: start)],
            sourceSHA256: ContentDigest.sha256(Data("source".utf8)), userFeedbackID: UUIDv7.make())
        let edit = RegionPlannerEdit.addLocalLayer(layerID: layerID, maskTrackID: target.maskTrackID,
            maskRevisionDigest: digest, sourceRange: range, opacity: 0.75, ops: OpsV1(exposureEV: 0.5))
        let invented = RegionPlannerEdit.addLocalLayer(layerID: layerID, maskTrackID: target.maskTrackID,
            maskRevisionDigest: ContentDigest.sha256(Data("unreviewed mask".utf8)), sourceRange: range,
            opacity: 0.75, ops: OpsV1(exposureEV: 0.5))
        let global: JSONValue = .object(["edit_type": .string("set_global_parameter"), "path": .string("/global_ops/0/params/ev"),
                                         "value": .number(0.5), "purpose": .string("aesthetic")])
        let valid = try HTTPFixture.Reply.proposedEdit(edit.wire())
        let mock = try HTTPFixture([.valid, valid, .proposedEdit(invented.wire()), .proposedEdit(global)])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let config = try configuration()
        let capability = try await planner.probe(configuration: config, policy: permitted)
        let result = try await planner.propose(snapshot: scoped, configuration: config, capability: capability,
                                               policy: permitted, validate: { _ in })
        XCTAssertEqual(try scope.regionCandidates(result.proposal).first?.edits, [edit])
        for _ in 0..<2 {
            do {
                _ = try await planner.propose(snapshot: scoped, configuration: config, capability: capability,
                                              policy: permitted, validate: { _ in })
                XCTFail("An unauthorized edit became a provider proposal")
            } catch let error as CloudPlannerError { XCTAssertEqual(error, .invalidProposal) }
        }
        let requests = await mock.recorded()
        let body = try CanonicalJSON.decode(JSONValue.self, from: XCTUnwrap(requests[1].httpBody))
        let contextText = try XCTUnwrap(body["messages"]?.arrayValue?.first?["content"]?.arrayValue?.first?["text"]?.stringValue)
        let context = try CanonicalJSON.decode(JSONValue.self, from: Data(contextText.utf8))
        XCTAssertEqual(context["allowed_targets"]?.arrayValue?.first?["mask_revision_digest"], .string(digest))
        let inputs = body["tools"]?.arrayValue?.first?["input_schema"]?["properties"]?["candidates"]?["items"]?["properties"]
        let allowedEdits = inputs?["edits"]?["items"]?["oneOf"]?.arrayValue?.compactMap {
            $0["properties"]?["edit_type"]?["const"]?.stringValue
        }
        XCTAssertEqual(allowedEdits, ["add_local_layer", "request_appearance_lock"])
    }

    func testDisabledAndUnauthorizedProposalsDoNotBecomeApplicableEdits() async throws {
        let invalidPath = JSONValue.object(["edit_type": .string("set_global_parameter"),
            "path": .string("/global_ops/0/params/unknown"), "value": .number(0.5), "purpose": .string("aesthetic")])
        let recognizedPath = JSONValue.object(["edit_type": .string("set_global_parameter"),
            "path": .string("/global_ops/0/params/ev"), "value": .number(0.5), "purpose": .string("aesthetic")])
        let mock = HTTPFixture([.valid, .unapprovedEdit, .invalidPrivacyClaim,
                                .proposedEdit(invalidPath), .proposedEdit(recognizedPath)])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let configuration = try configuration()
        let snapshot = try snapshot()
        let disabled = CloudPlanningPolicy(globalEnabled: true, projectAllows: false, userInitiated: true)
        do {
            _ = try await planner.probe(configuration: configuration, policy: disabled)
            XCTFail("A disabled project sent a provider check")
        } catch let error as CloudPlannerError { XCTAssertEqual(error, .disabled) }
        var requests = await mock.recorded()
        XCTAssertTrue(requests.isEmpty)

        let capability = try await planner.probe(configuration: configuration, policy: permitted)
        for _ in 0..<3 {
            do {
                _ = try await planner.propose(snapshot: snapshot, configuration: configuration, capability: capability,
                                              policy: permitted, validate: { _ in })
                XCTFail("An unauthorized provider attempt became a proposal")
            } catch let error as CloudPlannerError { XCTAssertEqual(error, .invalidProposal) }
        }
        let accepted = try await planner.propose(snapshot: snapshot, configuration: configuration, capability: capability,
                                                 policy: permitted, validate: { _ in })
        XCTAssertEqual(accepted.proposal["candidates"]?.arrayValue?.first?["edits"]?.arrayValue, [recognizedPath])
        requests = await mock.recorded()
        XCTAssertEqual(requests.count, 5)
    }

    func testHTTPFailuresTruncationAndMultipleToolCallsRemainTyped() async throws {
        for (fixture, expected): (HTTPFixture.Reply, CloudPlannerError) in [
            (.status(401, retryAfter: nil), .authentication),
            (.status(404, retryAfter: nil), .modelUnavailable),
            (.status(429, retryAfter: "300"), .rateLimited),
            (.truncated, .invalidProposal),
            (.multipleTools, .invalidProposal),
            (.tooLarge, .responseTooLarge)
        ] {
            let mock = HTTPFixture([fixture])
            let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
            do {
                _ = try await planner.probe(configuration: configuration(), policy: permitted)
                XCTFail("Expected \(expected) from provider")
            } catch let error as CloudPlannerError {
                XCTAssertEqual(error, expected)
            }
            let requests = await mock.recorded()
            XCTAssertEqual(requests.count, 1)
        }
    }

    func testThinkingBlocksBesideTheToolCallAreIgnored() async throws {
        let mock = HTTPFixture([.thinking])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let verified = try await planner.probe(configuration: configuration(), policy: permitted)
        XCTAssertEqual(verified.resolvedModelID, "claude-fixture-frozen")
    }

    func testTextOnlyReplyRetriesOnceWithTheSameRequest() async throws {
        let mock = HTTPFixture([.textOnly, .valid])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        _ = try await planner.probe(configuration: configuration(), policy: permitted)
        let requests = await mock.recorded()
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].httpBody, requests[1].httpBody)

        let repeated = HTTPFixture([.textOnly, .textOnly, .valid])
        do {
            _ = try await AnthropicPlanner(credentials: FixtureCredentials(), transport: repeated)
                .probe(configuration: configuration(), policy: permitted)
            XCTFail("A second text-only reply became a proposal")
        } catch let error as CloudPlannerError {
            XCTAssertEqual(error, .invalidProposal)
        }
        let repeatedRequests = await repeated.recorded()
        XCTAssertEqual(repeatedRequests.count, 2)
    }

    func testCancellationStopsWaitingForProvider() async throws {
        let mock = HTTPFixture([.hang])
        let planner = AnthropicPlanner(credentials: FixtureCredentials(), transport: mock)
        let configuration = try configuration()
        let policy = permitted
        let task = Task { try await planner.probe(configuration: configuration, policy: policy) }
        for _ in 0..<100 {
            if await !mock.recorded().isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled provider request returned a result")
        } catch is CancellationError {}
        let requests = await mock.recorded()
        XCTAssertEqual(requests.count, 1)
    }

    private var permitted: CloudPlanningPolicy {
        CloudPlanningPolicy(globalEnabled: true, projectAllows: true, userInitiated: true)
    }

    private func configuration() throws -> CloudPlannerConfiguration {
        try CloudPlannerConfiguration(configurationID: UUIDv7.make(), modelID: "claude-fixture")
    }

    private func snapshot(includeMaximumImages: Bool = false) throws -> CloudPlanningSnapshot {
        let exampleIDs = includeMaximumImages ? (0..<3).map { _ in UUIDv7.make() } : []
        let scope = try CloudProposalScope(
            contextID: UUIDv7.make(), projectID: UUIDv7.make(), projectRevision: 12, sourceAssetID: UUIDv7.make(),
            clipInstanceID: UUIDv7.make(), clipMappingVersionID: UUIDv7.make(), baseGradeVersionID: UUIDv7.make(),
            themeID: UUIDv7.make(), themeVersionID: UUIDv7.make(), proposalID: UUIDv7.make(), candidateIDs: [UUIDv7.make()],
            allowedParameters: [.exposure], approvedExampleIDs: Set(exampleIDs)
        )
        let recipe = RecipeV1(sourceAssetID: scope.sourceAssetID, clipInstanceID: scope.clipInstanceID, inputProfileID: .sRGB)
        let sources = try (0..<(includeMaximumImages ? 8 : 1)).map { _ in try CloudProxyImage.syntheticProbe() }
        let references = try (0..<(includeMaximumImages ? 3 : 0)).map { _ in
            try CloudReferenceFrame(image: CloudProxyImage.syntheticProbe(), facets: ["palette"], strength: 0.5)
        }
        let examples = try exampleIDs.map { id in
            try CloudExamplePair(exampleID: id, themeID: scope.themeID, themeVersionID: scope.themeVersionID,
                                 source: CloudProxyImage.syntheticProbe(), result: CloudProxyImage.syntheticProbe())
        }
        return try CloudPlanningSnapshot(scope: scope, instruction: "Lift the brightest shadows.", requestedScope: .shot,
                                         recipe: recipe, representativeFrames: sources, selectedReferences: references,
                                         rankedExamples: examples)
    }
}

private struct FixtureCredentials: CloudCredentialStore {
    static let fixtureKey = "key-used-only-in-http-fixtures"
    func credential(configurationID: UUID) throws -> String? { Self.fixtureKey }
}

private actor HTTPFixture: CloudHTTPTransport {
    enum Reply: Sendable {
        case valid
        case status(Int, retryAfter: String?)
        case truncated
        case multipleTools
        case thinking
        case textOnly
        case unapprovedEdit
        case proposedEdit(JSONValue)
        case invalidPrivacyClaim
        case tooLarge
        case hang
    }

    private var replies: [Reply]
    private var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func recorded() -> [URLRequest] { requests }

    func execute(_ request: URLRequest, bodyLimit: Int) async throws -> CloudHTTPResponse {
        requests.append(request)
        guard !replies.isEmpty else { throw CloudPlannerError.providerUnavailable }
        let reply = replies.removeFirst()
        switch reply {
        case let .status(code, retry):
            return CloudHTTPResponse(status: code, requestID: "req_fixture", retryAfter: retry, body: Data())
        case .tooLarge:
            return CloudHTTPResponse(status: 200, requestID: "req_fixture", retryAfter: nil,
                                     body: Data(repeating: 0, count: bodyLimit + 1))
        case .hang:
            try await Task.sleep(for: .seconds(10))
            throw CloudPlannerError.providerUnavailable
        default:
            break
        }

        let message = try CanonicalJSON.decode(JSONValue.self, from: request.httpBody ?? Data())
        let tool = message["tools"]?.arrayValue?.first
        guard case let .object(fields)? = tool?["input_schema"]?["properties"] else {
            throw CloudPlannerError.invalidScope
        }
        var proposal = fields.compactMapValues { $0["const"] }
        proposal["status"] = .string("no_change")
        proposal["candidates"] = .array([])
        proposal["needs_input"] = .null
        proposal["explanation"] = .string("No change recommended.")
        if case .unapprovedEdit = reply {
            proposal["status"] = .string("proposed")
            proposal["explanation"] = nil
            let candidateID = fields["candidates"]?["items"]?["properties"]?["candidate_id"]?["enum"]?.arrayValue?.first ?? .null
            proposal["candidates"] = .array([.object([
                "candidate_id": candidateID,
                "label": .string("Unlock editing"),
                "edits": .array([.object(["edit_type": .string("remove_lock"), "url": .string("https://example.invalid")])]),
                "rationale": .object(["summary": .string("Remove lock"), "evidence_ids": .array([]), "edit_paths": .array([])])
            ])])
        }
        if case let .proposedEdit(edit) = reply {
            proposal["status"] = .string("proposed")
            proposal["explanation"] = nil
            proposal["candidates"] = .array([.object([
                "candidate_id": fields["candidates"]?["items"]?["properties"]?["candidate_id"]?["enum"]?.arrayValue?.first ?? .null,
                "label": .string("Brighter jacket"), "edits": .array([edit]),
                "rationale": .object(["summary": .string("Lift exposure in the selected mask."),
                                       "evidence_ids": .array([]), "edit_paths": .array([])])
            ])])
        }
        if case .invalidPrivacyClaim = reply {
            proposal["planner_identity"] = .object(["adapter_id": .string("invented"), "model_id": .string("alternate"),
                                                    "is_mock": .bool(false)])
        }
        let use: JSONValue = .object(["type": .string("tool_use"), "name": .string("propose_grade"), "input": .object(proposal)])
        var blocks = [use]
        var stop = "tool_use"
        switch reply {
        case .multipleTools: blocks.append(use)
        case .truncated: stop = "max_tokens"
        case .thinking:
            blocks.insert(.object(["type": .string("thinking"), "thinking": .string(""),
                                   "signature": .string("fixture-signature")]), at: 0)
        case .textOnly:
            blocks = [.object(["type": .string("text"), "text": .string("No change is needed.")])]
            stop = "end_turn"
        default: break
        }
        let response = try CanonicalJSON.encode(JSONValue.object([
            "stop_reason": .string(stop),
            "model": .string("claude-fixture-frozen"),
            "content": .array(blocks),
            "usage": .object(["input_tokens": .number(45), "output_tokens": .number(9)])
        ]))
        return CloudHTTPResponse(status: 200, requestID: "req_fixture", retryAfter: nil, body: response)
    }
}
