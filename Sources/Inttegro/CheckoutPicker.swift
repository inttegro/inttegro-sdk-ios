import PassKit
import SwiftUI

struct CheckoutPicker: View {
    let methods: [PaymentSheetSession.PaymentMethod]
    var applePayEnabled = false
    let choose: (PaymentSheetSession.PaymentMethod, Bool) -> Void
    @State private var expanded = false
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    private let logos: Set<String> = ["link", "amazon_pay", "bancontact", "cashapp", "eps", "ideal", "klarna", "paypal", "revolut_pay"]

    var body: some View {
        let more = methods.filter(\.isAdditional)
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a payment method")
                .font(.headline.weight(.regular))
                .accessibilityAddTraits(.isHeader)
            if applePayEnabled, let card = methods.first(where: { $0.stripeType == "card" && $0.source == .new }),
               PKPaymentAuthorizationController.canMakePayments(usingNetworks: [.visa, .masterCard, .amex, .discover]) {
                PayWithApplePayButton(.plain) { choose(card, true) }
                    .payWithApplePayButtonStyle(.automatic)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            ForEach(methods.filter { !$0.isAdditional }) { method in
                row(method)
                    .overlay(shape.stroke(Color(uiColor: .separator), lineWidth: 0.6))
            }
            if !more.isEmpty {
                VStack(spacing: 0) {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack {
                            Text(expanded ? "Show fewer methods" : "More payment methods")
                            Spacer()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if expanded {
                        ForEach(more) { method in
                            Divider()
                            row(method)
                        }
                    }
                }
                .overlay(shape.stroke(Color(uiColor: .separator), lineWidth: 0.6))
            }
        }
        .multilineTextAlignment(.leading)
    }

    private func row(_ method: PaymentSheetSession.PaymentMethod) -> some View {
        Button {
            choose(method, false)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(method.label)
                    if method.source == .saved, let detail = method.detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                icon(method.stripeType).accessibilityHidden(true)
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: method.isAdditional ? 50 : 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func icon(_ type: String?) -> some View {
        if let type {
            if logos.contains(type) {
                Image("inttegro_" + type, bundle: PaymentSheetResources.bundle)
                    .resizable().scaledToFit().frame(width: 26, height: 26)
            } else {
                Image(systemName: type == "card" ? "creditcard" : type == "mb_way" ? "iphone" : "building.columns")
            }
        } else {
            HStack(spacing: 5) {
                ForEach(["MTN", "Telecel", "AirtelTigo"], id: \.self) { network in
                    Image("InttegroMobileMoney" + network, bundle: PaymentSheetResources.bundle)
                        .resizable().scaledToFit().frame(width: 22, height: 22)
                }
            }
        }
    }
}
