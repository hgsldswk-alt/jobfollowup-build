import SwiftUI

struct PremiumOffer {
    let feature: PremiumFeature
    let consumeOnConfirm: Bool
    let action: () -> Void
}

extension View {
    @MainActor func premiumAccess(_ offer: Binding<PremiumOffer?>, paywall: Binding<Bool>) -> some View {
        modifier(PremiumAccessModifier(offer: offer, paywall: paywall))
    }
}

@MainActor
private struct PremiumAccessModifier: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Binding var offer: PremiumOffer?
    @Binding var paywall: Bool

    func body(content: Content) -> some View {
        content
            .alert(L.t("premium.once"), isPresented: Binding(
                get: { offer != nil }, set: { if !$0 { offer = nil } }
            ), presenting: offer) { request in
                Button(L.t("premium.useOnce")) {
                    Task {
                        do {
                            if request.consumeOnConfirm {
                                let feature = request.feature
                                try await model.mutate(effects: false) { try $0.usePreview(feature) }
                            }
                            request.action()
                        } catch JobError.requiresPro { paywall = true }
                        catch { model.error = message(for: error) }
                    }
                }.testID("premium.confirm")
                Button(L.t("action.cancel"), role: .cancel) {}
            } message: { _ in
                Text(L.t("premium.onceDetail"))
            }
            .sheet(isPresented: $paywall) { PaywallView(store: model.purchases) }
    }
}

extension AppModel {
    func requestPremium(_ feature: PremiumFeature, offer: Binding<PremiumOffer?>,
                        paywall: Binding<Bool>, consumeOnConfirm: Bool = true, action: @escaping () -> Void) {
        if hasPro { action() }
        else if state?.usedPreviews?.contains(feature) == true { paywall.wrappedValue = true }
        else { offer.wrappedValue = PremiumOffer(feature: feature, consumeOnConfirm: consumeOnConfirm, action: action) }
    }
}
