import Testing
@testable import OribarExtensions

@Suite("OribarExtensions Stub")
struct OribarExtensionsStubTests {
    @Test func moduleInstantiates() {
        let module = OribarExtensionsModule()
        #expect(module.providerID == "io.oribar.extensions")
    }
}
