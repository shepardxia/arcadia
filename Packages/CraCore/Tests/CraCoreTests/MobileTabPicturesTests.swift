import CoreGraphics
import CraCore
import Foundation
import Testing

/// Which tabs' pictures the iPhone keeps in memory, and which cards of the tab row hold one.
struct MobileTabPicturesTests {
    private let phone = CGSize(width: 402, height: 874)

    @Test func onlyTheLastUsedSavedPicturesStay() {
        var pictures = MobileTabPictures()
        let ids = (0..<40).map { _ in UUID() }
        let gone = ids.flatMap { pictures.usedSaved($0) }
        #expect(gone == Array(ids.dropLast(MobileTabPictures.kept)))
    }

    @Test func aPictureLookedAtAgainOutlivesOlderOnes() {
        var pictures = MobileTabPictures()
        let ids = (0..<MobileTabPictures.kept).map { _ in UUID() }
        for id in ids { _ = pictures.usedSaved(id) }
        pictures.used(ids[0])
        #expect(pictures.usedSaved(UUID()) == [ids[1]])
    }

    /// An incognito tab's picture, or one still being written, is nowhere but in memory.
    @Test func aPictureNotOnDiskIsNeverLetGo() {
        var pictures = MobileTabPictures()
        let incognito = UUID(), retaken = UUID()
        pictures.used(incognito)
        _ = pictures.usedSaved(retaken)
        pictures.forget(retaken)
        let gone = (0..<40).flatMap { _ in pictures.usedSaved(UUID()) } + pictures.memoryWarning()
        #expect(!gone.contains(incognito))
        #expect(!gone.contains(retaken))
    }

    @Test func aMemoryWarningLetsEverySavedPictureGo() {
        var pictures = MobileTabPictures()
        let ids = [UUID(), UUID()]
        for id in ids { _ = pictures.usedSaved(id) }
        #expect(pictures.memoryWarning() == ids)
        #expect(pictures.memoryWarning().isEmpty)
    }

    /// However many tabs are open, only a handful of cards hold a picture.
    @Test(arguments: [1, 2, 5, 20, 40, 500])
    func aFewCardsHoldAPicture(count: Int) {
        for position in stride(from: 0, through: CGFloat(count - 1), by: count > 100 ? 7.3 : 0.1) {
            #expect(MobileTabCarousel.pictured(position: position, count: count, in: phone).count <= 7)
        }
        #expect(MobileTabCarousel.pictured(position: 0, count: 0, in: phone).isEmpty)
    }

    /// Every card with a part on screen that the card in front leaves open has its picture, on a phone and with side insets.
    @Test(arguments: [CGFloat(0), 200])
    func everyCardThatShowsHasItsPicture(inset: CGFloat) {
        let screen = CGSize(width: phone.width + 2 * inset, height: phone.height), insets = (left: inset, right: inset), count = 20
        for position in stride(from: CGFloat(0), through: 19, by: 0.05) {
            let held = MobileTabCarousel.pictured(position: position, count: count, in: screen, sideInsets: insets)
            let centring = MobileTabCarousel.endCentring(position: position, count: count)
            let lefts = (0..<count).map {
                MobileTabCarousel.placement(relative: CGFloat($0) - position, in: screen, sideInsets: insets, centring: centring).frame.minX
            }
            for index in 0..<(count - 1) where lefts[index] < screen.width && lefts[index + 1] > 0 { #expect(held.contains(index)) }
        }
    }
}
