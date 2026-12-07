import SwiftUI

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.jobAccent) private var accent
    @ObservedObject var store: StoreModel
    var continueFree: (() -> Void)?

    private var owned: Bool { model.state?.entitlement.purchasedPro == true }
    private var price: String? { store.pro?.displayPrice ?? (Launch.testing ? L.t("pay.testPrice") : nil) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    if !owned, let entitlement = model.state?.entitlement, entitlement.remainingDays(at: model.now) > 0 {
                        Label(model.planLabel, systemImage: "clock").font(.footnote.weight(.semibold))
                    }
                    comparison
                    VStack(alignment: .leading, spacing: 14) {
                        feature("pay.unlimited", benefit: "pay.unlimitedDetail", icon: "tray.full.fill", color: accent)
                        feature("pay.history", benefit: "pay.historyDetail", icon: "clock.arrow.circlepath", color: .teal)
                        feature("pay.charts", benefit: "pay.chartsDetail", icon: "chart.bar.fill", color: .blue)
                        feature("pay.csv", benefit: "pay.csvDetail", icon: "tablecells", color: .brown)
                        feature("pay.reminders", benefit: "pay.remindersDetail", icon: "bell.badge.fill", color: .orange)
                        feature("pay.widgets", benefit: "pay.widgetsDetail", icon: "rectangle.grid.1x2.fill", color: .teal)
                        feature("pay.organization", benefit: "pay.organizationDetail", icon: "folder.fill", color: .blue)
                    }.paperCard()
                }.padding(16)
            }
            .background(Paper.background)
            .safeAreaInset(edge: .bottom, spacing: 0) { checkout }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if let continueFree { continueFree() } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.title2)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(L.t("action.close")).testID("paywall.close")
                }
            }
            .task { await store.load() }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Image(systemName: "doc.text.fill").font(.title2)
                    .rotationEffect(.degrees(-13)).offset(x: 6, y: 4)
                Image(systemName: "tray.full.fill").font(.system(size: 48, weight: .semibold))
                    .zIndex(1)
                Image(systemName: "checkmark.circle.fill").font(.title2)
                    .rotationEffect(.degrees(12)).offset(x: -3, y: -11)
            }
            .foregroundStyle(.white).accessibilityHidden(true)
            Text(L.t("pay.title")).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(L.t("pay.hero")).font(.subheadline).foregroundStyle(.white.opacity(0.94))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background {
            RoundedRectangle(cornerRadius: 20).fill(LinearGradient(
                colors: [accent, accent.opacity(0.86)], startPoint: .topLeading, endPoint: .bottomTrailing
            ))
        }
        .shadow(color: accent.opacity(0.16), radius: 10, x: 0, y: 4)
    }

    private var comparison: some View {
        VStack(spacing: 8) {
            comparisonRow("", "pay.free", "pay.premium", header: true)
            Divider()
            comparisonRow("pay.applications", "pay.five", "pay.noLimit")
            comparisonRow("pay.timeline", "pay.recent", "pay.history")
            comparisonRow("widget.title", "pay.widgetDefault", "pay.widgetAll")
            comparisonRow("settings.reminders", "pay.basic", "pay.flexible")
        }.paperCard()
    }

    private func comparisonRow(_ label: String, _ free: String, _ premium: String, header: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label.isEmpty ? "" : L.t(label)).frame(maxWidth: .infinity, alignment: .leading)
            Text(L.t(free)).frame(maxWidth: .infinity)
            Text(L.t(premium)).frame(maxWidth: .infinity).foregroundStyle(accent)
        }
        .font(.caption.weight(header ? .bold : .medium))
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private func feature(_ key: String, benefit: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t(key)).font(.subheadline.bold())
                Text(L.t(benefit)).font(.footnote).foregroundStyle(Paper.muted)
            }
        }.accessibilityElement(children: .combine)
    }

    private var checkout: some View {
        VStack(spacing: 5) {
            if owned {
                Label(L.t("pay.owned"), systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(accent)
            } else if let price {
                Button {
                    if let product = store.pro { Task { await store.buy(product, update: model.applyPurchase) } }
                } label: {
                    VStack(spacing: 3) {
                        Label(L.f("pay.buy", price), systemImage: "lock.open.fill").font(.headline)
                        Text(L.t("pay.once")).font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(.white).background(accent, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).testID("paywall.buy").disabled(store.busy || store.pro == nil)
            } else {
                PrimaryButton(title: L.t("pay.load"), id: "paywall.load") { Task { await store.load() } }
            }
            Text(L.t("pay.noSubscriptionAds")).font(.caption).foregroundStyle(Paper.muted)
            if continueFree == nil {
                restoreButton
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { restoreButton; continueButton }
                    VStack(spacing: 0) { restoreButton; continueButton }
                }
            }
            if store.busy { ProgressView() }
            if let notice = store.notice {
                Text(notice).font(.footnote).foregroundStyle(Paper.muted).multilineTextAlignment(.center).testID("paywall.notice")
            }
        }
        .padding(.horizontal, 16).padding(.top, 10)
        .background(Paper.card.shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: -4))
    }

    private var restoreButton: some View {
        TextAction(title: L.t("pay.restore"), id: "paywall.restore") {
            Task { await store.restore(model.applyPurchase) }
        }.disabled(store.busy)
    }

    private var continueButton: some View {
        TextAction(title: L.t(owned ? "action.close" : "pay.continue"), id: "paywall.continue") { continueFree?() }
    }
}
