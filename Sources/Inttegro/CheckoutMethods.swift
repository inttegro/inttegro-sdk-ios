import Foundation

struct NativeStripeAccount: Decodable, Equatable, Sendable {
    let publishableKey: String
    let accountID: String?
    enum CodingKeys: String, CodingKey {
        case publishableKey = "publishable_key"
        case accountID = "account_id"
    }
    var valid: Bool {
        publishableKey.range(of: "^pk_(test|live)_[A-Za-z0-9]+$", options: .regularExpression) != nil &&
            (accountID == nil || accountID?.range(of: "^acct_[A-Za-z0-9]+$", options: .regularExpression) != nil)
    }
}

struct MobileMoneyQuote: Equatable, Sendable, Decodable {
    let id: String
    let amount: Amount
    let invoiceAmount: Amount
    let rate: String
    let expiresAt: String

    struct Amount: Equatable, Sendable, Decodable {
        let value: Int
        let currency: String
    }
    enum CodingKeys: String, CodingKey {
        case id, amount, rate
        case invoiceAmount = "invoice_amount"
        case expiresAt = "expires_at"
    }
    var converted: PaymentSheetSession.Money { .init(value: amount.value, currency: "GHS") }
    var expiry: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: expiresAt) ?? ISO8601DateFormatter().date(from: expiresAt)
    }

    func valid(for original: PaymentSheetSession.Money) -> Bool {
        original.value > 0 && original.currency.uppercased() != "GHS" &&
            invoiceAmount.value == original.value && invoiceAmount.currency.uppercased() == original.currency.uppercased() &&
            amount.value > 0 && amount.currency.uppercased() == "GHS" &&
            id.range(of: "^mq_[a-f0-9]{64}$", options: .regularExpression) != nil &&
            rate.range(of: #"^(?:0|[1-9]\d{0,11})(?:\.\d{1,12})?$"#, options: .regularExpression) != nil &&
            rate.contains(where: { "123456789".contains($0) }) && (expiry ?? .distantPast) > Date()
    }
}

// Upper has already applied merchant and customer-country eligibility. A saved
// instrument occupies its type's slot, leaving the new form in More.
struct CheckoutMethods: Decodable {
    struct Rule: Decodable {
        let enabled: Bool
        let stripe: NativeStripeAccount?
        let preferred: Bool?
        let local: Bool?
        let rank: Int?
        var priority: Int { rank.flatMap { $0 > 0 ? $0 : nil } ?? .max }
    }

    let rules: [String: Rule]
    let legacy: Bool
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let types = try? value.decode([String].self) {
            legacy = true
            rules = Dictionary(types.enumerated().map { index, type in
                (type, Rule(enabled: true, stripe: nil, preferred: nil, local: nil, rank: index + 1))
            }, uniquingKeysWith: { first, _ in first })
        } else {
            legacy = false
            rules = try value.decode([String: Rule].self)
        }
    }

    static let reserved: Set<String> = [
        "automatic", "direct", "hosted", "hosted_redirect", "stripe", "attached", "choose",
        "type", "constructor", "prototype", "apple_pay", "google_pay"
    ]
    private static let labels = [
        "apple_pay": "Apple Pay",
        "amazon_pay": "Amazon Pay",
        "google_pay": "Google Pay",
        "card": "Card",
        "cashapp": "Cash App Pay",
        "ideal": "iDEAL | Wero",
        "link": "Link",
        "revolut_pay": "Revolut Pay",
        "mb_way": "MB WAY",
        "paypal": "PayPal",
        "sepa_debit": "SEPA Direct Debit",
        "us_bank_account": "US bank account",
        "au_becs_debit": "BECS Direct Debit",
        "bacs_debit": "Bacs Direct Debit",
        "afterpay_clearpay": "Afterpay / Clearpay",
        "alipay": "Alipay",
        "bancontact": "Bancontact",
        "eps": "EPS",
        "fpx": "FPX",
        "blik": "BLIK",
        "oxxo": "OXXO",
        "p24": "Przelewy24",
        "wechat_pay": "WeChat Pay",
        "mobilepay": "MobilePay",
        "paynow": "PayNow",
        "payto": "PayTo",
        "twint": "TWINT",
        "upi": "UPI",
    ]

    static func label(_ type: String) -> String {
        let fallback = type.replacingOccurrences(of: "_", with: " ")
        return labels[type] ?? (fallback.prefix(1).uppercased() + fallback.dropFirst())
    }

    func choices(saved: PaymentSheetSession.PaymentMethod?, allowMoMo: Bool) -> [PaymentSheetSession.PaymentMethod] {
        let types = rules.filter { type, rule in
            rule.enabled && (type == "mobile_money" ? allowMoMo : rule.stripe?.valid == true) && !Self.reserved.contains(type) &&
                type.range(of: "^[a-z][a-z0-9_]{0,63}$", options: .regularExpression) != nil
        }.sorted { a, b in
            if (a.value.preferred == true) != (b.value.preferred == true) { return a.value.preferred == true }
            if a.value.priority != b.value.priority { return a.value.priority < b.value.priority }
            return a.key < b.key
        }.map(\.key)
        let local = types.first { rules[$0]?.local == true }
        var primary = Array(types.prefix(1))
        if let local {
            if local == primary.first { primary = Array(types.prefix(2)) }
            else if local == "mobile_money", primary.first == "card" { primary.insert(local, at: 0) }
            else { primary.append(local) }
        }
        let savedType = saved.map { $0.stripeType ?? "mobile_money" }
        var methods: [PaymentSheetSession.PaymentMethod] = []
        for type in types {
            if var saved, type == savedType {
                saved.stripe = rules[type]?.stripe
                saved.isAdditional = !primary.contains(type)
                methods.append(saved)
            }
            let mobile = type == "mobile_money"
            let title = Self.label(type)
            var method = PaymentSheetSession.PaymentMethod(
                id: mobile ? "new_mobile_money" : "stripe_\(type)",
                kind: mobile ? .mobileMoney : .stripe, source: .new,
                label: mobile ? (savedType == type ? "Use another mobile money number" : "Mobile Money") : title,
                detail: mobile ? "MTN MoMo, Telecel Cash, or AirtelTigo Money" : nil
            )
            method.stripe = rules[type]?.stripe
            method.stripeType = mobile ? nil : type
            method.isAdditional = !primary.contains(type) || type == savedType
            methods.append(method)
        }
        if legacy, let saved, saved.kind == .mobileMoney, allowMoMo, !types.contains("mobile_money") {
            methods.insert(saved, at: 0)
        }
        let top = primary.compactMap { type in
            methods.first { ($0.stripeType ?? "mobile_money") == type && !$0.isAdditional }
        }
        return top + methods.filter { !top.contains($0) }
    }
}
