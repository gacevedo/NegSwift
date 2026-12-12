//
//  EngineSessionFilmStripSelectionTests.swift
//  NegSwiftTests
//

import Foundation
import Testing
@testable import NegSwift

/// `selectFrames(_:)` — set-based film strip selection from the native sidebar `List`.
@Suite(.serialized)
struct EngineSessionFilmStripSelectionTests {
    @MainActor
    private func makeSession(frameCount: Int = 4) -> (EngineSession, [UUID]) {
        let session = EngineSession.preview
        let frames = (0 ..< frameCount).map { index in
            ScanFrame(
                id: UUID(),
                url: URL(fileURLWithPath: "/strip/frame\(index).tif"),
                path: "/strip/frame\(index).tif",
                name: "frame\(index).tif"
            )
        }
        session.setFramesForTests(frames)
        session.setFilmStripSelectionForTests(primary: frames[1].id, ids: [frames[1].id])
        return (session, frames.map(\.id))
    }

    @Test @MainActor func singleIDMakesThatFramePrimary() async {
        let (session, ids) = makeSession()
        await session.selectFrames([ids[3]])
        #expect(session.selectedFrameID == ids[3])
        #expect(session.selectedFrameIDs == [ids[3]])
    }

    @Test @MainActor func extendingSelectionKeepsCurrentPrimary() async {
        let (session, ids) = makeSession()
        await session.selectFrames([ids[1], ids[2], ids[3]])
        #expect(session.selectedFrameID == ids[1])
        #expect(session.selectedFrameIDs == [ids[1], ids[2], ids[3]])
    }

    @Test @MainActor func droppingPrimaryPromotesFirstAddedFrameInStripOrder() async {
        let (session, ids) = makeSession()
        await session.selectFrames([ids[3], ids[2]])
        #expect(session.selectedFrameID == ids[2])
        #expect(session.selectedFrameIDs == [ids[2], ids[3]])
    }

    @Test @MainActor func droppingPrimaryWithoutAdditionsPromotesFirstRemaining() async {
        let (session, ids) = makeSession()
        await session.selectFrames([ids[1], ids[2], ids[3]])
        await session.selectFrames([ids[2], ids[3]])
        #expect(session.selectedFrameID == ids[2])
    }

    @Test @MainActor func emptyOrUnknownSelectionIsIgnored() async {
        let (session, ids) = makeSession()
        await session.selectFrames([])
        await session.selectFrames([UUID()])
        #expect(session.selectedFrameID == ids[1])
        #expect(session.selectedFrameIDs == [ids[1]])
    }
}
