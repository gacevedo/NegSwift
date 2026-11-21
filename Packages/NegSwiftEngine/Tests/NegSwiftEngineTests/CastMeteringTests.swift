import Foundation
import Testing
@testable import NegSwiftEngine

/// NegPy `meter.rs` `_subject_cells`: foliage and sky sectors never enter a near-neutral set.
/// Offsets are in normalized negative space, so a green scene reads as R and B above G.
struct CastMeteringTests {
    @Test func grayIsNotASubject() {
        #expect(!CastMetering.isSubject(0.5, 0.5, 0.5))
        #expect(!CastMetering.isSubject(0.51, 0.5, 0.51))
    }

    @Test func foliageAndSkyAreSubjects() {
        #expect(CastMetering.isSubject(0.60, 0.50, 0.60))
        #expect(CastMetering.isSubject(0.60, 0.50, 0.40))
    }

    @Test func magentaSceneIsNotASubject() {
        #expect(!CastMetering.isSubject(0.40, 0.50, 0.40))
    }
}
