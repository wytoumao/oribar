import Testing
@testable import OribarClipboard

@Suite("OribarClipboard Stub")
struct OribarClipboardStubTests {
    @Test func moduleInstantiates() {
        let module = OribarClipboardModule()
        #expect(module.providerID == "io.oribar.clipboard")
    }
}
