# Inttegro SDK for iOS

[Studio guide](https://studio.inttegro.dev/mobile/ios)

Present native Inttegro Checkout without sending secret API keys through your
iOS application.

## Install

Build with Xcode 26 or later. The minimum deployment target is iOS 16.

In Xcode, choose **File → Add Package Dependencies** and enter:

```text
https://github.com/inttegro/inttegro-sdk-ios.git
```

Or add Inttegro to your package manifest:

```swift
dependencies: [
    .package(
        url: "https://github.com/inttegro/inttegro-sdk-ios.git",
        from: "0.5.1"
    ),
]
```

For CocoaPods, add the tagged source to your `Podfile` and run `pod install`.

```ruby
pod 'Inttegro', :git => 'https://github.com/inttegro/inttegro-sdk-ios.git', :tag => 'v0.5.1'
```

Import the `Inttegro` module in your app.

```swift
import Inttegro
```

SwiftUI applications can present `InttegroPaymentSheet` directly or use the
`inttegroPaymentSheet` view modifier. UIKit applications can use
`PaymentSheet.present(from:completion:)`.

The Swift package exposes two focused products:

- `Inttegro` contains the native payment sheet, Checkout contract, and
  host-owned telemetry APIs used by Swift applications.
- `InttegroBridge` contains the Objective-C-compatible coordinator used by
  framework adapters. Native applications do not need to link it.

CocoaPods retains the compatibility-friendly `Inttegro` module while compiling
both source areas for the official React Native and Flutter integrations. Those
wrappers share `PaymentSheetCoordinator` instead of reimplementing Checkout or
presentation behavior.

## Native payment flow

Rebuild your app with version `0.5.1` to offer cards, wallets and eligible local methods.

### Test card payment

The iOS simulator shows a direct payment, the bank's 3D Secure challenge
and the result after Checkout confirmed payment.

<table>
  <tr>
    <td><img src="https://studio.inttegro.dev/img/sdk/mobile/payment-sheet-ios-card.png" alt="iOS card entry for a €12.50 direct payment" width="220"></td>
    <td><img src="https://studio.inttegro.dev/img/sdk/mobile/payment-sheet-ios-3ds.png" alt="iOS 3D Secure test challenge asking for a one-time code" width="220"></td>
    <td><img src="https://studio.inttegro.dev/img/sdk/mobile/payment-sheet-ios-paid.png" alt="The iOS sheet confirms payment of €12.50 to Inttegro Direct" width="220"></td>
  </tr>
</table>

### Mobile Money demo

These screens show number entry and provider approval with sample data.
For a foreign invoice, the payer also reviews the rate and exact GHS debit.

<table>
  <tr>
    <td><img src="https://studio.inttegro.dev/img/sdk/mobile/payment-sheet-ios-methods.png" alt="Enter a Ghanaian Mobile Money account number" width="270"></td>
    <td><img src="https://studio.inttegro.dev/img/sdk/mobile/payment-sheet-ios-authorization.png" alt="Approve a Mobile Money payment on the phone" width="270"></td>
  </tr>
</table>

### Order and payment lifecycle

For a Buy link, **Continue** prepares the finalized Order from the selected
variant, quantity, amount and customer details. The sheet can then offer
eligible methods for the actual total. **Pay** submits the selected method.

Pass either the public Checkout Order ID created by your backend or a public
Purchase Intent from a Buy link. Never embed `INTTEGRO_API_KEY` in an iOS
application. The default adapter retrieves the Order from
`/checkout/lookup` and submits the selected method to `/checkout/pay` with
a stable idempotency key. Mobile Money includes GHS quote review for foreign
invoices. Customers enter card details inside the sheet or use Apple Pay
on a supported device. Other methods open a native form. If a bank asks
the customer to switch apps or open a browser, the sheet checks the Order
when they return and reports success only after payment is confirmed.

## Configure app returns and Apple Pay

Use Swift 6.1 or later. CocoaPods prepares the required frameworks automatically
for released versions. If you install pods from a local checkout, first run
`sh prepare-stripe.sh` from the repository root.
If your app already uses Stripe, include its frameworks only once in the app target.

Register `inttegro-<lowercase-bundle-id>` in the app’s URL Types. For
`org.example.Store` the URL scheme is `inttegro-org.example.store`. SwiftUI
handles incoming URLs in the sheet. For UIKit, pass each app or scene URL
to `PaymentSheet.handleStripeReturn(url)` before your normal routing. Keep
the merchant’s `returnURL` separate from this callback.

For Apple Pay, enable the capability in Xcode and
[register your merchant ID with Stripe](https://docs.stripe.com/apple-pay?platform=ios).
In `Info.plist` set `InttegroApplePayMerchantID` to that ID and
`InttegroMerchantCountryCode` to the merchant’s two-letter uppercase country code.
For example, use `merchant.org.example.store` and `IE` for an Irish merchant.
The device also needs an eligible card in Wallet.

## Sheet options

Use `PaymentSheetConfiguration.Features` to opt into line-item presentation or
invoice and receipt downloads on the completed sheet. Those three capabilities
default to off. `allowPaymentMethodChange` defaults to `true`; set it to `false`
when an attached payment method must not be replaced. Orders without an
attached method still collect one.

For a Buy link, initialize with
`PaymentSheetConfiguration(purchaseIntentID:title:returnURL:appearance:telemetry:features:)`.
Both Order and Purchase Intent configurations accept a visible `title` and an
appearance theme of `.light`, `.dark`, or `.system`; `.system` is the default.
The native sheet retrieves the authoritative product choices and lets the
payer choose the variant, quantity, customer identity, and—when supported—
amount. Continue prepares the finalized Order with an idempotency key, then
shows eligible methods for the confirmed amount.

The native sheet supports payer-supplied mobile-money and billing-detail forms,
plus confirmation-code request and submission. HTTPS provider redirects open
in `SFSafariViewController`; provider or device approval keeps the sheet in a
waiting state while it refreshes the public Checkout projection. A response
that needs an unsupported action or is still processing is never reported as a
completed payment.

## Checkout lifecycle

Pass `eventHandler` for application behavior and use the completion callback
for the one terminal event. The lifecycle matches Inttegro's web, Android,
React Native, and Flutter SDKs; a completed result contains the full client-safe
Order snapshot rather than a Payment ID.

```swift
let sheet = PaymentSheet(
    configuration: configuration,
    telemetryEventHandler: nil,
    eventHandler: handleCheckoutEvent
)
sheet.present(from: viewController) { result in
    if case let .completed(event) = result {
        verifyOrderFromBackend(event.order!.id)
    }
}
```

Each event includes `occurredAt`, `flowID`, and a monotonic `sequence` for the
presentation. Order-backed events include a client-safe `order`; action and
failure events add sanitized `action` or `failure` values. Lifecycle delivery
does not depend on telemetry being enabled.

## Telemetry

UIKit hosts can receive diagnostic and network events separately from the
Checkout lifecycle:

```swift
let configuration = try PaymentSheetConfiguration(
    orderID: orderID,
    telemetry: .init(
        traceParent: currentTraceParent,
        traceState: currentTraceState
    )
)
let sheet = PaymentSheet(
    configuration: configuration,
    telemetryEventHandler: { event in
        recordInttegroEvent(event)
    }
)
```

`InttegroPaymentSheet` and the `inttegroPaymentSheet` modifier accept the same
`telemetryEventHandler`. Inttegro does not install an exporter; the host maps
events into its own OpenTelemetry provider, logs, or diagnostics. Events never
contain Order or Payment IDs, customer or payer data, payment-method details,
bodies, redirect URLs, or raw error messages.

Checkout mutations honor a valid `Retry-After` response once while preserving
the original idempotency key. Diagnostic events can include `requestID` and
`retryAfterSeconds` for support correlation and retry UX.
