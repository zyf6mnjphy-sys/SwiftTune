import XCTest
@testable import SwiftTune
@testable import SwiftTuneCore

final class AppModelPresentationTests: XCTestCase {
    @MainActor func testNoticeClearsFromButtonAndPresentationDismissal() async throws {
        let root = try Fixtures.temp(); defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(paths: .init(root: root), player: AudioPlayerEngine(audioEnabled: false, mediaCommandsEnabled: false), loadFromDisk: false, keyPresence: false)
        XCTAssertFalse(model.noticePresentation.wrappedValue)
        model.notice = UserNotice(title: "部分歌曲未找到匹配", text: "测试提示")
        XCTAssertTrue(model.noticePresentation.wrappedValue)
        model.notice = nil
        XCTAssertFalse(model.noticePresentation.wrappedValue)
        model.notice = UserNotice(title: "再次显示", text: "Escape")
        model.noticePresentation.wrappedValue = false
        XCTAssertNil(model.notice); XCTAssertFalse(model.noticePresentation.wrappedValue)
    }
    func testSpacebarIsNeverConsumedInSheetsAlertsSettingsOrTextEditing() {
        XCTAssertTrue(PlaybackKeyboardPolicy.allowsSpace(isPlayerWindow: true, hasModalWindow: false, hasAttachedSheet: false, isSheet: false, isEditingText: false, hasNotice: false))
        for flag in 0..<6 {
            XCTAssertFalse(PlaybackKeyboardPolicy.allowsSpace(isPlayerWindow: flag != 0, hasModalWindow: flag == 1,
                hasAttachedSheet: flag == 2, isSheet: flag == 3, isEditingText: flag == 4, hasNotice: flag == 5))
        }
    }
}
