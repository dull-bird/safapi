import Testing
@testable import SafariPiCore

struct PiModelProviderGroupTests {
    @Test func modelsAreGroupedByExactProviderNotUpstreamNameOrID() throws {
        let hkrc = PiModelInfo(provider: "openai-hkrc", id: "shared", name: "Claude", reasoning: true, contextWindow: 200000)
        let agy = PiModelInfo(provider: "antigravity", id: "shared", name: "Claude")
        let original = [agy, hkrc, hkrc]
        let groups = PiModelProviderGroup.grouped(original, selectedProvider: "openai-hkrc")
        #expect(groups.count == 2)
        #expect(groups.first?.id == "openai-hkrc")
        #expect(groups.first?.displayName == "HKRC")
        #expect(groups.first?.models == [hkrc])
        let agyGroup = try #require(groups.first(where: { $0.id == "antigravity" }))
        #expect(agyGroup.displayName == "AGY (Antigravity)")
        #expect(agyGroup.models == [agy])
        #expect(hkrc.qualifiedKey != agy.qualifiedKey)
        #expect(original == [agy, hkrc, hkrc])
    }

    @Test func groupingDoesNotCreateUnavailableProvidersOrChangeSelection() {
        #expect(PiModelProviderGroup.grouped([], selectedProvider: "antigravity").isEmpty)
        let model = PiModelInfo(provider: "custom-provider", id: "a", name: "")
        let groups = PiModelProviderGroup.grouped([model], selectedProvider: "missing")
        #expect(groups.map(\.id) == ["custom-provider"])
        #expect(groups.first?.displayName == "custom-provider")
        #expect(groups.first?.models.first?.displayName == "a")
        #expect(groups.first?.models.first?.provider == "custom-provider")
    }

    @Test func sortingIsNaturalAndPreservesOpaqueProviderIdentity() {
        let values = [
            PiModelInfo(provider: "Custom", id: "10", name: "Model 10"),
            PiModelInfo(provider: "custom", id: "same", name: "Model 1"),
            PiModelInfo(provider: "Custom", id: "2", name: "Model 2")
        ]
        let groups = PiModelProviderGroup.grouped(values, selectedProvider: "Custom")
        #expect(groups.map(\.id) == ["Custom", "custom"])
        #expect(groups.first?.models.map(\.id) == ["2", "10"])
        #expect(groups.last?.models.map(\.id) == ["same"])
    }
}
