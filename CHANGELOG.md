# Changelog

## 0.5.1 - 2026-12-31

- Read payment credentials for the active attempt inside the native payment sheet.

## 0.5.0 - 2026-12-28

- Show Apple Pay, preferred and local methods, then **More payment methods**.
- Review foreign-currency Mobile Money payments in GHS inside the sheet.
- Collect cards in the Inttegro sheet and support native payment forms and wallets for direct and MoR merchants.
- Verify payment with Checkout after authentication. See the README for app return and wallet setup.
- Prepare the Order on Continue for Buy links so the payer sees eligible methods.
- Report the selected method type in payment sheet change events.

## 0.4.3 - 2026-10-17

- Add configurable payment-sheet titles.
- Support light, dark, and system appearance modes.

## 0.4.2 - 2026-10-17

- Present fixed-price, customer-selected, and variant Buy-link choices natively.
- Create the finalized Order and start payment together only when the payer
  presses Pay with confirmed Buy-link and payment details.

## 0.4.1 - 2026-10-16

- Align Swift with the canonical Checkout lifecycle shared by Inttegro's web
  and mobile SDKs.
- Return the terminal lifecycle event from payment-sheet presentation and
  include the client-safe Order snapshot when Checkout completes.
- Publish explicit payment-action, processing, recoverable-attempt-failure,
  cancellation, and terminal-failure events with sanitized payloads.
- Keep application lifecycle delivery independent of optional diagnostic
  telemetry.
- Report the installed iOS SDK version correctly in Checkout requests.

## 0.3.0 - 2026-10-03

- Retry a transient Checkout mutation once after the server-directed delay while
  retaining the original idempotency key.
- Include bounded request IDs and retry delays in native failures and telemetry.
- Let customers choose and revise amounts for `customer_selected_amount` prices,
  including the affected item in mixed-price Orders.
- Keep fixed-price items locked while exposing an accessible, compact amount-change
  affordance for editable line items.
- Refine the native payment sheet's entry, confirmation, authorization, and
  completion states on Android.
- Split native framework bridges from the focused iOS and Android payment modules.

## 0.2.0 - 2026-09-10

- Add the native iOS and Android payment sheet, Checkout transport, lifecycle
  telemetry, optional line items, and post-payment document actions.
