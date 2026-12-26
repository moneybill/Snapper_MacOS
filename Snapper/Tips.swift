import StoreKit

/// The optional tip, an in-app purchase that can be bought again and again. It unlocks nothing.
enum TipJar {
    /// As set up in App Store Connect, and in Snapper.storekit for trying it from Xcode.
    static let coffeeID = "com.raineystreetsoftware.snapper.coffee"

    enum Outcome { case thanks, pending, cancelled }

    /// Nil if the App Store can't be reached, or doesn't sell it here.
    static func coffee() async -> Product? {
        try? await Product.products(for: [coffeeID]).first
    }

    @MainActor
    static func buy(_ product: Product) async throws -> Outcome {
        switch try await product.purchase() {
        case .success(let result):
            await result.unsafePayloadValue.finish()  // nothing to unlock, so nothing to verify first
            return .thanks
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    /// Finishes tips that come through outside of buy(): one a parent approves later, or one cut short by quitting.
    static func finishLateTips() {
        Task.detached {
            for await result in Transaction.updates { await result.unsafePayloadValue.finish() }
        }
    }
}
