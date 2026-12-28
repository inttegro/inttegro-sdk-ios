#!/bin/sh
# CocoaPods executes this after checking out the Inttegro release tag.
set -eu
cd "$(dirname "$0")"
version=27.2.0
sha256=985acb2808a4d49e4fd173a89ee65f6a19760a0a0e1135d10c1778512c5e953a
archive=$(mktemp "${TMPDIR:-/tmp}/inttegro-stripe.XXXXXXXX")
trap 'rm -f "$archive"' EXIT
curl --fail --silent --show-error --location --retry 2 --proto '=https' \
    "https://github.com/stripe/stripe-ios/releases/download/$version/Stripe.xcframework.zip" \
    --output "$archive"
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 -c -
unzip -qo "$archive" \
    'Stripe3DS2.xcframework/*' 'StripeApplePay.xcframework/*' 'StripeCore.xcframework/*' \
    'StripeFinancialConnectionsLite.xcframework/*' 'StripePayments.xcframework/*' \
    'StripePaymentsUI.xcframework/*' 'StripePaymentSheet.xcframework/*' 'StripeUICore.xcframework/*' \
    -d StripeFrameworks
