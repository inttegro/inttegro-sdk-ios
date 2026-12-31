import Foundation
import Testing
@testable import Inttegro

@Suite("Checkout payment sheet adapter")
struct CheckoutPaymentSheetAdapterTests {
    @Test("Loads Buy-link choices before paying the selected product")
    func loadsThenPaysFixedPricePurchaseIntent() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "purchase_intent": {
                "id": "sale_fixed",
                "merchant": {"app_name": "Field & Form"},
                "quantity": {"min": 1, "max": 4},
                "product": {"id": "prod_fixed", "name": "Woven basket"},
                "price": {
                  "type": "fixed_amount",
                  "nominal": {"value": 1250, "currency": "ghs"}
                }
              }
            }
            """,
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "payment": {
                  "status": "initiated",
                  "amount": {"value": 1250, "currency": "ghs"},
                  "payment_method_types": {}
                },
                "invoice": {"beneficiary": {"name": "Field & Form"}}
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)

        let intent = try await adapter.retrievePurchaseIntent(
            purchaseIntentID: "sale_fixed"
        )

        #expect(intent.products.first?.fixedAmount?.value == 1_250)
        #expect(intent.maximumQuantity == 4)
        let lookupRequest = try #require(await transport.request(for: "/checkout/lookup"))
        let lookupBody = try #require(lookupRequest.httpBody)
        let lookupJSON = try #require(
            JSONSerialization.jsonObject(with: lookupBody) as? [String: Any]
        )
        #expect(lookupJSON["purchase_intent_id"] as? String == "sale_fixed")
        let requestMeta = try #require(lookupJSON["request_meta"] as? [String: Any])
        let responseMeta = try #require(requestMeta["response"] as? [String: Any])
        let projection = try #require(responseMeta["projection"] as? [String: Any])
        let product = try #require(projection["product"] as? [String: Any])
        #expect(product["omit"] as? [String] == ["media"])
        #expect(await transport.request(for: "/checkout/pay") == nil)

        let result = try await adapter.payPurchaseIntent(
            purchaseIntentID: "sale_fixed",
            purchaseSelection: .init(
                productID: "prod_fixed",
                quantity: 2,
                customer: .init(name: "Ama Mensah", emailAddress: "ama@example.com")
            ),
            paymentSelection: .mobileMoney(.init(
                network: .mtn,
                accountNumber: "0244000042"
            ))
        )

        #expect(result.session.id == "or_test")
        #expect(result.outcome == .pending(nil))
        let request = try #require(await transport.request(for: "/checkout/pay"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["purchase_intent_id"] as? String == "sale_fixed")
        #expect(json["variant_product_id"] as? String == "prod_fixed")
        #expect(json["quantity"] as? Int == 2)
        let customer = try #require(json["customer_data"] as? [String: String])
        #expect(customer["name"] == "Ama Mensah")
        #expect(customer["email_address"] == "ama@example.com")
        #expect(json["payment_method_data"] != nil)
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") != nil)
    }

    @Test("Maps and pays a customer-selected amount")
    func mapsCustomerSelectedAmount() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "purchase_intent": {
                "id": "sale_test",
                "merchant": {"app_name": "Field & Form"},
                "quantity": {"min": 1},
                "product": {"id": "prod_test", "name": "Community garden"},
                "price": {
                  "id": "pr_test",
                  "type": "customer_selected_amount",
                  "customer_selected_amount": {
                    "currency": "ghs",
                    "minimum": 500,
                    "maximum": 5000,
                    "suggested_amounts": [
                      {"id": "recommended", "value": 1000, "recommended": true}
                    ]
                  }
                }
              }
            }
            """,
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "payment": {
                  "status": "initiated",
                  "amount": {"value": 1250, "currency": "ghs"},
                  "payment_method_types": ["mobile_money"]
                },
                "invoice": {"beneficiary": {"name": "Field & Form"}}
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)

        let intent = try await adapter.retrievePurchaseIntent(
            purchaseIntentID: "sale_test"
        )
        let product = try #require(intent.products.first)
        let selection = try #require(product.amountSelection)
        let result = try await adapter.payPurchaseIntent(
            purchaseIntentID: "sale_test",
            purchaseSelection: .init(
                productID: product.id,
                quantity: 1,
                selectedAmount: .init(value: 1_250, currency: "GHS"),
                customer: .init(name: "Ama Mensah", phoneNumber: "0244000042")
            ),
            paymentSelection: .mobileMoney(.init(
                network: .mtn,
                accountNumber: "0244000042"
            ))
        )

        #expect(selection.minimum == 500)
        #expect(selection.suggestions.first?.value == 1_000)
        #expect(result.session.id == "or_test")
        let request = try #require(await transport.request(for: "/checkout/pay"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["purchase_intent_id"] as? String == "sale_test")
        let amount = try #require(json["selected_amount"] as? [String: Any])
        #expect(amount["currency"] as? String == "ghs")
        #expect(amount["value"] as? Int == 1_250)
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") != nil)
    }

    @Test("Returns the created Order when Purchase Intent payment fails")
    func returnsCreatedOrderOnPurchasePaymentFailure() async throws {
        let transport = SequencedStubTransport(responses: [
            .init(
                statusCode: 402,
                body: """
                {
                  "order": {
                    "id": "or_retry",
                    "status": "requires_payment",
                    "expires_at": "2030-01-02T03:04:05Z",
                    "payment": {
                      "status": "failed",
                      "amount": {"value": 1250, "currency": "ghs"},
                      "payment_method_types": ["mobile_money"]
                    },
                    "invoice": {"beneficiary": {"name": "Field & Form"}}
                  },
                  "error": {
                    "code": "payment_failed",
                    "message": "The payment could not be completed."
                  }
                }
                """,
                headers: ["X-Request-Id": "req_failed_payment"]
            ),
        ])
        let adapter = CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { request in try await transport.execute(request) }
        )

        let result = try await adapter.payPurchaseIntent(
            purchaseIntentID: "sale_fixed",
            purchaseSelection: .init(
                productID: "prod_fixed",
                quantity: 1,
                customer: .init(name: "Ama Mensah")
            ),
            paymentSelection: .mobileMoney(.init(
                network: .mtn,
                accountNumber: "0244000042"
            ))
        )

        #expect(result.session.id == "or_retry")
        #expect(result.outcome == nil)
        #expect(result.failure?.code == "payment_failed")
        #expect(result.failure?.requestID == "req_failed_payment")
    }

    @Test("Updates the selected amount on the existing Order")
    func updatesCustomerSelectedAmount() async throws {
        let transport = StubTransport(responses: [
            "/checkout/select_amount": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "payment": {
                  "status": "initiated",
                  "amount": {"value": 2500, "currency": "ghs"},
                  "payment_method_types": ["mobile_money"]
                },
                "invoice": {"beneficiary": {"name": "Field & Form"}}
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)

        _ = try await adapter.updateAmount(
            orderID: "or_test",
            lineItemID: "li_customer_selected",
            amount: .init(value: 2_500, currency: "GHS")
        )

        let request = try #require(await transport.request(for: "/checkout/select_amount"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["purchase_intent_id"] == nil)
        #expect(json["order_id"] as? String == "or_test")
        let lineItems = try #require(json["line_items"] as? [[String: Any]])
        let lineItem = try #require(lineItems.first)
        #expect(lineItem["id"] as? String == "li_customer_selected")
        let amount = try #require(lineItem["selected_amount"] as? [String: Any])
        #expect(amount["value"] as? Int == 2_500)
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") != nil)
    }

    @Test("Maps the public checkout without retaining customer details")
    func mapsLookupResponse() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "customer": {
                  "id": "cus_private",
                  "name": "Private Customer",
                  "email_address": "private@example.com"
                },
                "payment": {
                  "id": "py_test",
                  "status": "initiated",
                  "amount": {"value": 12500, "currency": "ghs"},
                  "payment_method": {
                    "id": "pm_test",
                    "type": "mobile_money",
                    "mobile_money": {
                      "network": "mtn",
                      "account_number": "****0042",
                      "last4": "0042"
                    }
                  }
                },
                "invoice": {
                  "beneficiary": {
                    "name": "Field & Form",
                    "invoice_support_line": "Questions? Contact the merchant."
                  }
                }
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)

        let session = try await adapter.retrieveCheckout(orderID: "or_test")

        #expect(session.id == "or_test")
        #expect(session.merchant.displayName == "Field & Form")
        #expect(session.amount == .init(value: 12_500, currency: "GHS"))
        #expect(session.paymentMethods == [
            .init(
                id: "pm_test",
                kind: .mobileMoney,
                label: "MTN Mobile Money",
                detail: "Account ending in 0042"
            ),
        ])
        let request = try #require(await transport.request(for: "/checkout/lookup"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["order_id"] as? String == "or_test")
        #expect(json["include_native_payment_methods"] as? Bool == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("Maps line items and document links from Checkout")
    func mapsOptionalCheckoutContent() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "line_item_group": {
                  "line_items": [
                    {
                      "type": "product",
                      "product": {
                        "id": "li_product",
                        "name": "Woven basket",
                        "price": {
                          "type": "fixed_amount",
                          "fixed_amount": {"value": 5000, "currency": "GHS"}
                        },
                        "quantity": 2
                      }
                    },
                    {
                      "type": "shipping",
                      "shipping": {
                        "id": "li_shipping",
                        "label": "Delivery",
                        "fee": {"value": 2500, "currency": "GHS"}
                      }
                    }
                  ],
                  "total": {"value": 12500, "currency": "GHS"}
                },
                "payment": {
                  "status": "initiated",
                  "amount": {"value": 12500, "currency": "GHS"},
                  "payment_method_types": ["mobile_money"]
                },
                "invoice": {
                  "format": {
                    "pdf": {"url": "https://pages.inttegro.com/invoices/or_test/pdf"}
                  },
                  "beneficiary": {"name": "Field & Form"}
                }
              }
            }
            """,
        ])

        let session = try await makeAdapter(transport).retrieveCheckout(orderID: "or_test")

        #expect(session.lineItems == [
            .init(
                id: "li_product",
                name: "Woven basket",
                quantity: 2,
                total: .init(value: 10_000, currency: "GHS")
            ),
            .init(
                id: "li_shipping",
                name: "Delivery",
                total: .init(value: 2_500, currency: "GHS")
            ),
        ])
        #expect(
            session.documents.invoiceURL?.absoluteString
                == "https://pages.inttegro.com/invoices/or_test/pdf"
        )
        #expect(session.documents.receiptURL == nil)
    }

    @Test("Returns paid document links with the completion outcome")
    func mapsCompletionDocuments() async throws {
        let transport = StubTransport(responses: [
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "paid",
                "payment": {
                  "id": "py_test",
                  "status": "paid",
                  "receipt": {
                    "format": {
                      "pdf": {"url": "https://pages.inttegro.com/invoices/or_test/receipt"}
                    }
                  }
                },
                "invoice": {
                  "format": {
                    "pdf": {"url": "https://pages.inttegro.com/invoices/or_test/pdf"}
                  }
                }
              }
            }
            """,
        ])
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        let outcome = try await makeAdapter(transport).pay(
            session: session,
            selection: .saved(method)
        )

        #expect(outcome == .completed(
            documents: .init(
                invoiceURL: URL(string: "https://pages.inttegro.com/invoices/or_test/pdf"),
                receiptURL: URL(string: "https://pages.inttegro.com/invoices/or_test/receipt")
            )
        ))
    }

    @Test("Rejects attached card methods until card payments are supported")
    func rejectsAttachedCardMethod() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "expires_at": "2030-01-02T03:04:05Z",
                "payment": {
                  "id": "py_test",
                  "status": "initiated",
                  "amount": {"value": 12500, "currency": "GHS"},
                  "payment_method_types": ["mobile_money"],
                  "payment_method": {
                    "id": "pm_card",
                    "type": "card",
                    "card": {"brand": "visa"}
                  }
                },
                "invoice": {"beneficiary": {"name": "Field & Form"}}
              }
            }
            """,
        ])

        do {
            _ = try await makeAdapter(transport).retrieveCheckout(orderID: "or_test")
            Issue.record("Expected the attached card method to be rejected")
        } catch let error as PaymentSheetError {
            #expect(error.code == "unsupported_payment_method")
        }
    }

    @Test("Pays with the attached method and an idempotency key")
    func paysAttachedMethod() async throws {
        let transport = StubTransport(responses: [
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "paid",
                "customer": {"id": "cus_private", "name": "Private Customer"},
                "payment": {
                  "id": "py_test",
                  "status": "paid",
                  "amount": {"value": 12500, "currency": "GHS"}
                }
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        let outcome = try await adapter.pay(
            session: session,
            selection: .saved(method)
        )
        _ = try await adapter.pay(
            session: session,
            selection: .saved(method)
        )

        #expect(outcome == .completed())
        let request = try #require(await transport.request(for: "/checkout/pay"))
        let key = try #require(request.value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(UUID(uuidString: key) != nil)
        #expect(await transport.idempotencyKeys(for: "/checkout/pay") == [key, key])
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == [
            "order_id": "or_test",
            "payment_method_id": "pm_test",
        ])
    }

    @Test("Returns a native confirmation challenge")
    func returnsConfirmationChallenge() async throws {
        let transport = StubTransport(responses: [
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "customer": {"id": "cus_private", "name": "Private Customer"},
                "payment": {
                  "id": "py_test",
                  "status": "requires_action",
                  "amount": {"value": 12500, "currency": "GHS"},
                  "next_action": {
                    "type": "confirm_payment",
                    "confirm_payment": {
                      "expires_at": "2030-01-02T03:04:05Z",
                      "request": {
                        "id": "sc_test",
                        "recipient": "+233244000042",
                        "sent_via": "sms",
                        "token_size": 6
                      }
                    }
                  }
                }
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        let outcome = try await adapter.pay(session: session, selection: .saved(method))

        guard case let .requiresConfirmation(challenge) = outcome else {
            Issue.record("Expected a confirmation challenge")
            return
        }
        #expect(challenge.paymentID == "py_test")
        #expect(challenge.confirmationID == "sc_test")
        #expect(challenge.recipient == "••• ••• 0042")
        #expect(challenge.sentVia == "sms")
        #expect(challenge.tokenSize == 6)
    }

    @Test("Explains when no supported payment method is available")
    func requiresAttachedMethod() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "customer": {"id": "cus_private", "name": "Private Customer"},
                "payment": {
                  "id": "py_test",
                  "status": "initiated",
                  "amount": {"value": 12500, "currency": "GHS"}
                }
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)

        do {
            _ = try await adapter.retrieveCheckout(orderID: "or_test")
            Issue.record("Expected an attached payment method to be required")
        } catch let error as PaymentSheetError {
            #expect(error.code == "payment_method_required")
        }
    }

    @Test("Honors the shared method map for saved and new methods")
    func sharedMethodEligibility() async throws {
        func lookup(_ rules: String, failed: Bool = false, currency: String = "GHS") async throws -> PaymentSheetSession {
            let transport = StubTransport(responses: [
                "/checkout/lookup": """
                {"order":{"id":"or_test","status":"requires_payment","payment":{
                  "amount":{"value":12500,"currency":"\(currency)"},
                  "payment_method_types":\(rules),
                  "method_lookup_failed":\(failed),
                  "payment_method":{"id":"pm_test","type":"mobile_money"}
                }}}
                """
            ])
            return try await makeAdapter(transport).retrieveCheckout(orderID: "or_test")
        }

        let session = try await lookup(#"{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"},"preferred":true},"mobile_money":{"enabled":true,"rank":2,"local":true}}"#)
        #expect(session.paymentMethods.map(\.id) == ["pm_test", "stripe_card", "new_mobile_money"])
        #expect(session.paymentMethods.map(\.isAdditional) == [false, false, true])
        #expect(session.defaultMethodID == nil)
        let card = try await lookup(#"{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"}}}"#)
        let method = try #require(card.paymentMethods.first)
        #expect(method.stripe?.accountID == "acct_merchant")
        do {
            _ = try await lookup(#"{"mobile_money":{"enabled":true}}"#, currency: "EUR")
            Issue.record("A foreign invoice requires quote approval")
        } catch let error as PaymentSheetError {
            #expect(error.code == "unsupported_payment_method")
        }
        for rules in ["{}", #"{"mobile_money":{"enabled":false}}"#] {
            do {
                _ = try await lookup(rules)
                Issue.record("A saved method must not bypass Checkout eligibility")
            } catch let error as PaymentSheetError {
                #expect(error.code == "unsupported_payment_method")
            }
        }
        do {
            _ = try await lookup("{}", failed: true)
            Issue.record("Expected a transient method lookup error")
        } catch let error as PaymentSheetError {
            #expect(error.code == "checkout_unavailable")
        }
    }

    @Test("Maps a new mobile money option without an attached method")
    func mapsNewMobileMoneyOption() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "payment": {
                  "id": "py_test",
                  "status": "initiated",
                  "amount": {"value": 12500, "currency": "GHS"},
                  "payment_method_types": ["mobile_money"]
                }
              }
            }
            """,
        ])

        let session = try await makeAdapter(transport).retrieveCheckout(orderID: "or_test")

        #expect(session.paymentMethods.count == 1)
        #expect(session.paymentMethods[0].source == .new)
        #expect(session.paymentMethods[0].kind == .mobileMoney)
    }

    @Test("Saves a new mobile money method with owner details")
    func paysWithNewMobileMoney() async throws {
        let transport = StubTransport(responses: [
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "paid",
                "customer": {"id": "cus_private", "name": "Private Customer"},
                "payment": {
                  "id": "py_test",
                  "status": "paid",
                  "amount": {"value": 12500, "currency": "GHS"}
                }
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )
        let input = PaymentSheetMobileMoneyInput(
            network: .mtn,
            accountNumber: "+233244000042",
            billingDetails: .init(
                name: "A Payer",
                phoneNumber: "+353850000042",
                address: .init(line1: "1 Main Street", city: "Dublin", country: "IE")
            ),
            savePaymentMethod: true
        )

        let outcome = try await adapter.pay(session: session, selection: .mobileMoney(input))

        #expect(outcome == .completed())
        let request = try #require(await transport.request(for: "/checkout/pay"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["order_id"] as? String == "or_test")
        #expect(json["save_payment_method"] as? Bool == true)
        let method = try #require(json["payment_method_data"] as? [String: Any])
        #expect(method["type"] as? String == "mobile_money")
        let mobileMoney = try #require(method["mobile_money"] as? [String: Any])
        #expect(mobileMoney["network"] as? String == "mtn")
        #expect(mobileMoney["account_number"] as? String == "+233244000042")
        let billing = try #require(method["billing_details"] as? [String: Any])
        #expect(billing["name"] as? String == "A Payer")
        let address = try #require(billing["address"] as? [String: Any])
        #expect(address["country"] as? String == "IE")
        #expect(json["shipping"] == nil)
    }

    @Test("Requests a new confirmation code")
    func requestsNewConfirmationCode() async throws {
        let transport = StubTransport(responses: [
            "/checkout/request_confirmation": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "payment": {
                  "id": "py_test",
                  "status": "requires_action",
                  "next_action": {
                    "type": "confirm_payment",
                    "confirm_payment": {
                      "expires_at": "2030-01-02T03:04:05Z",
                      "request": {
                        "id": "sc_test",
                        "recipient": "****0042",
                        "sent_via": "sms",
                        "token_size": 6
                      }
                    }
                  }
                }
              }
            }
            """,
        ])
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )

        let outcome = try await makeAdapter(transport).requestConfirmation(
            session: session,
            challenge: .init(confirmationID: "sc_previous", requiresNewCode: true)
        )

        guard case let .requiresConfirmation(challenge) = outcome else {
            Issue.record("Expected a confirmation challenge")
            return
        }
        #expect(challenge.confirmationID == "sc_test")
        let request = try #require(
            await transport.request(for: "/checkout/request_confirmation")
        )
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["order_id": "or_test"])
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") != nil)
    }

    @Test("Confirms a payment with the challenge identifiers")
    func confirmsPaymentToken() async throws {
        let transport = StubTransport(responses: [
            "/checkout/confirm_payment": """
            {
              "order": {
                "id": "or_test",
                "status": "paid",
                "customer": {"id": "cus_private", "name": "Private Customer"},
                "payment": {"id": "py_test", "status": "paid"}
              }
            }
            """,
        ])
        let adapter = makeAdapter(transport)
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )
        let challenge = PaymentSheetConfirmationChallenge(
            paymentID: "py_test",
            confirmationID: "sc_test"
        )

        let outcome = try await adapter.confirmPayment(
            session: session,
            challenge: challenge,
            token: "123456"
        )

        #expect(outcome == .completed())
        let request = try #require(await transport.request(for: "/checkout/confirm_payment"))
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == [
            "order_id": "or_test",
            "payment_id": "py_test",
            "confirmation_id": "sc_test",
            "token": "123456",
        ])
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") != nil)
    }

    @Test("Returns a secure provider redirect without retaining its beneficiary")
    func returnsProviderRedirect() async throws {
        let transport = StubTransport(responses: [
            "/checkout/pay": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "payment": {
                  "id": "py_test",
                  "status": "requires_action",
                  "next_action": {
                    "type": "redirect",
                    "redirect": {
                      "redirect_url": "https://pay.example.test/authorize",
                      "valid_until": "2030-01-02T03:04:05Z",
                      "latest_visit": {"ip_address": "192.0.2.42"}
                    }
                  }
                }
              }
            }
            """,
        ])
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        let outcome = try await makeAdapter(transport).pay(
            session: session,
            selection: .saved(method)
        )

        guard case let .pending(.redirect(url, expiresAt)) = outcome else {
            Issue.record("Expected a provider redirect")
            return
        }
        #expect(url.absoluteString == "https://pay.example.test/authorize")
        #expect(expiresAt == ISO8601DateFormatter().date(from: "2030-01-02T03:04:05Z"))
    }

    @Test("Returns provider authorization without exposing its beneficiary")
    func returnsProviderAuthorization() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "payment": {
                  "id": "py_test",
                  "status": "requires_action",
                  "next_action": {
                    "type": "authorize_payment",
                    "authorize": {
                      "scheme": "mobile_money",
                      "expires_at": "2030-01-02T03:04:05Z",
                      "beneficiary": "Private provider reference"
                    }
                  }
                }
              }
            }
            """,
        ])
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )

        let outcome = try await makeAdapter(transport).refreshPayment(session: session)

        guard case let .pending(.authorize(scheme, expiresAt)) = outcome else {
            Issue.record("Expected provider authorization")
            return
        }
        #expect(scheme == "mobile_money")
        #expect(expiresAt == ISO8601DateFormatter().date(from: "2030-01-02T03:04:05Z"))
        let request = try #require(await transport.request(for: "/checkout/lookup"))
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
    }

    @Test("Rejects a non-HTTPS provider redirect")
    func rejectsInsecureProviderRedirect() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "requires_payment",
                "payment": {
                  "id": "py_test",
                  "status": "requires_action",
                  "next_action": {
                    "type": "redirect",
                    "redirect": {"redirect_url": "http://pay.example.test/authorize"}
                  }
                }
              }
            }
            """,
        ])
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )

        do {
            _ = try await makeAdapter(transport).refreshPayment(session: session)
            Issue.record("Expected the provider redirect to be rejected")
        } catch let error as PaymentSheetError {
            #expect(error.code == "invalid_redirect_url")
        }
    }

    @Test("Refreshes a paid checkout without an idempotency key")
    func refreshesPaidCheckout() async throws {
        let transport = StubTransport(responses: [
            "/checkout/lookup": """
            {
              "order": {
                "id": "or_test",
                "status": "paid",
                "payment": {"id": "py_test", "status": "paid"}
              }
            }
            """,
        ])
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [],
            expiresAt: .distantFuture
        )

        let outcome = try await makeAdapter(transport).refreshPayment(session: session)

        #expect(outcome == .completed())
        let request = try #require(await transport.request(for: "/checkout/lookup"))
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
    }

    @Test("Retries a transient mutation once with the same idempotency key")
    func retriesTransientMutation() async throws {
        let transport = SequencedStubTransport(responses: [
            .init(
                statusCode: 503,
                body: #"{"error":{"code":"temporarily_unavailable","message":"Try again."}}"#,
                headers: ["X-Request-Id": "req_first", "Retry-After": "2"]
            ),
            .init(
                statusCode: 200,
                body: #"{"order":{"id":"or_test","status":"paid","payment":{"id":"py_test","status":"paid"}}}"#,
                headers: ["X-Request-Id": "req_second"]
            ),
        ])
        let adapter = CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { request in try await transport.execute(request) },
            retrySleeper: { _ in }
        )
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        let outcome = try await adapter.pay(session: session, selection: .saved(method))

        #expect(outcome == .completed())
        let keys = await transport.idempotencyKeys
        #expect(keys.count == 2)
        #expect(keys[0] == keys[1])
    }

    @Test("Preserves request metadata after the bounded retry is exhausted")
    func preservesFailureMetadata() async throws {
        let unavailable = SequencedStubTransport.Response(
            statusCode: 503,
            body: #"{"error":{"code":"temporarily_unavailable","message":"Try again."}}"#,
            headers: ["X-Request-Id": "req_retry", "Retry-After": "30"]
        )
        let transport = SequencedStubTransport(responses: [unavailable, unavailable])
        let adapter = CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { request in try await transport.execute(request) },
            retrySleeper: { _ in }
        )
        let method = PaymentSheetSession.PaymentMethod(
            id: "pm_test",
            kind: .mobileMoney,
            label: "MTN Mobile Money"
        )
        let session = PaymentSheetSession(
            id: "or_test",
            merchant: .init(displayName: "Field & Form"),
            amount: .init(value: 12_500, currency: "GHS"),
            paymentMethods: [method],
            expiresAt: .distantFuture
        )

        do {
            _ = try await adapter.pay(session: session, selection: .saved(method))
            Issue.record("Expected the transient error to be returned")
        } catch let error as PaymentSheetRequestError {
            #expect(error.code == "temporarily_unavailable")
            #expect(error.requestID == "req_retry")
            #expect(error.retryAfterSeconds == 30)
        }
    }

    @Test("Buy lookup, saved card, Ghana priority, native cancellation and verified completion")
    func mobileCheckout() async throws {
        let response = """
        {"order":{"id":"or_test","status":"requires_payment","payment":{
          "amount":{"value":1000,"currency":"GHS"},
          "next_action":{"type":"execute"},
          "payment_method":{"id":"pm_1","type":"card","card":{"last4":"4242"}},
          "payment_method_types":{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"},"rank":2},
            "link":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"},"rank":3},"ideal":{"enabled":false},
            "mobile_money":{"enabled":true,"local":true,"preferred":true}}
        }}}
        """
        let transport = StubTransport(responses: [
            "/buy/sale_test/intent": #"{"orderId":"or_test"}"#,
            "/checkout/lookup": response,
        ])
        let adapter = makeAdapter(transport)
        let selection = PaymentSheetPurchaseSelection(productID: "prod_1", quantity: 2, customer: .init(name: "Ama"))
        let session = try await adapter.preparePurchase(id: "sale_test", selection: selection)
        _ = try await adapter.preparePurchase(id: "sale_test", selection: selection)
        let keys = await transport.idempotencyKeys(for: "/buy/sale_test/intent")
        #expect(keys.count == 2 && keys.first == keys.last && keys.first?.hasPrefix("pages-buy-") == true)
        #expect(session.paymentMethods.map(\.id) == ["new_mobile_money", "pm_1", "stripe_card", "stripe_link"])
        #expect(session.paymentMethods.filter(\.isAdditional).map(\.id) == ["stripe_card", "stripe_link"])
        #expect(session.pickerMethods(allowChange: false).map(\.id) == ["pm_1"])
        #expect(session.paymentMethods[1].detail == "•••• 4242")
        let oneTime = response.replacingOccurrences(of: #""id":"pm_1""#, with: #""id":"pm_1","ephemeral":true"#)
        let retry = makeAdapter(StubTransport(responses: ["/checkout/lookup": oneTime]))
        let fresh = try await retry.retrieveCheckout(orderID: "or_test")
        #expect(fresh.paymentMethods.map(\.id) == ["new_mobile_money", "stripe_card", "stripe_link"])
        #expect(session.paymentMethods[1].stripe == session.paymentMethods[2].stripe)
        #expect(try await adapter.stripeResult(session: session) == nil)
        #expect(await transport.request(for: "/checkout/pay") == nil)
        let paid = makeAdapter(StubTransport(responses: [
            "/checkout/lookup": #"{"order":{"id":"or_test","status":"paid"}}"#
        ]))
        guard case .completed = try await paid.stripeResult(session: session) else {
            Issue.record("Expected a verified completion")
            return
        }
    }

    @Test("Closing the Stripe sheet checks the order, resets after cancellation and completes only once")
    @MainActor
    func nativeLifecycle() async throws {
        let unpaid = """
        {"order":{"id":"or_test","status":"requires_payment","payment":{
          "amount":{"value":1000,"currency":"GHS"},"next_action":{"type":"execute"},
          "payment_method_types":{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"},"preferred":true},
            "mobile_money":{"enabled":true,"local":true}}
        }}}
        """
        let paid = #"{"order":{"id":"or_test","status":"paid"}}"#
        let transport = SequencedStubTransport(responses: [unpaid, unpaid, paid].map {
            .init(statusCode: 200, body: $0, headers: [:])
        })
        let adapter = CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { request in try await transport.execute(request) }
        )
        let model = PaymentSheetViewModel(configuration: try .init(orderID: "or_test"), adapter: adapter)
        await model.load()
        let methods = try #require(model.currentSession?.paymentMethods)
        #expect(methods.map(\.id) == ["new_mobile_money", "stripe_card"])
        #expect(!model.canPay)
        let canceled = try #require(model.beginStripe(methods[1], wallet: false))
        #expect(model.beginStripe(methods[1], wallet: false) == nil)
        #expect(await model.finishStripe(canceled, result: .canceled) == nil)
        #expect(!model.isProcessing && !model.canPay)
        #expect(await transport.idempotencyKeys.isEmpty)
        let next = try #require(model.beginStripe(methods[1], wallet: false))
        _ = try await next.submit("pm_retry", returnURL: "inttegro-org.example://stripe-return")
        guard case .completed = await model.finishStripe(next, result: .completed) else {
            Issue.record("Expected an authoritative paid lookup")
            return
        }
        #expect(await model.finishStripe(next, result: .completed) == nil)
        #expect(await transport.idempotencyKeys.count == 1)
    }

    @Test("Only a current quote for the original invoice can fund Mobile Money")
    func foreignCurrency() async throws {
        let id = "mq_" + String(repeating: "a", count: 64)
        let response = """
        {"order":{"id":"or_test","status":"requires_payment","payment":{
          "amount":{"value":1000,"currency":"EUR"},"payment_method":{"id":"pm_1","type":"mobile_money"},
          "payment_method_types":{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"}},"mobile_money":{"enabled":true,"local":true}},
          "mobile_money_quote":{"id":"\(id)","invoice_amount":{"value":1000,"currency":"EUR"},
            "amount":{"value":12000,"currency":"GHS"},"rate":"12.00","expires_at":"2099-01-01T00:00:00Z"}
        }}}
        """
        let transport = StubTransport(responses: [
            "/checkout/lookup": response, "/checkout/pay": #"{"order":{"id":"or_test","status":"paid"}}"#
        ])
        let adapter = makeAdapter(transport)
        let session = try await adapter.retrieveCheckout(orderID: "or_test")
        #expect(session.amount.currency == "EUR")
        #expect(session.mobileMoneyQuote?.converted.value == 12000)
        _ = try await adapter.pay(session: session, selection: .saved(session.paymentMethods[0]))
        let request = await transport.request(for: "/checkout/pay")
        let data = try #require(request?.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["mobile_money_quote_id"] as? String == id)
        #expect(body["payment_method_id"] as? String == "pm_1")
        for invalid in [response.replacingOccurrences(of: "2099-", with: "2001-"),
                        response.replacingOccurrences(of: "12000", with: "0"),
                        response.replacingOccurrences(of: "invoice_amount", with: "missing")] {
            let stale = makeAdapter(StubTransport(responses: ["/checkout/lookup": invalid]))
            let updated = try await stale.retrieveCheckout(orderID: "or_test")
            #expect(updated.paymentMethods.map(\.id) == ["stripe_card"])
        }
    }

    @Test("Direct and MoR collect Stripe references with a scoped proof and invoice amount")
    func nativeReferences() async throws {
        for direct in [true, false] {
            let suffix = direct ? #","account_id":"acct_merchant""# : ""
            let config = #""publishable_key":"pk_test_example""# + suffix
            let type = direct ? "card" : "ideal"
            let field = direct ? "payment_method_id" : "confirmation_token_id"
            let reference = direct ? "pm_card123" : "ctoken_ideal123"
            let lookup = """
            {"order":{"id":"or_test","status":"requires_payment","payment":{
              "amount":{"value":1250,"currency":"EUR"},"payment_method_types":{
              "\(type)":{"enabled":true,"stripe":{\(config)}},"eps":{"enabled":true}}
            }}}
            """
            let response = """
            {"order":{"id":"or_test","status":"requires_payment","payment":{"status":"requires_action","next_action":{"type":"authenticate_payment"}}}}
            """
            let secret = "pi_test_secret_example"
            for mismatch in ["none", "account", "provider", "key"] {
                let changed = mismatch == "account" ? (direct ? "" : #","account_id":"acct_unrelated""#) : suffix
                let provider = mismatch == "provider" ? "unknown" : "stripe"
                let key = mismatch == "key" ? "pk_test_other" : "pk_test_example"
                let transport = StubTransport(responses: [
                    "/checkout/lookup": lookup, "/checkout/pay": response,
                    "/checkout/payment_credentials": """
                    {"payment_credentials":{"provider":"\(provider)","stripe":{"client_secret":"\(secret)","publishable_key":"\(key)"\(changed)}}}
                    """,
                ])
                let adapter = makeAdapter(transport)
                let session = try await adapter.retrieveCheckout(orderID: "or_test")
                #expect(session.paymentMethods.map(\.stripeType) == [type])
                let callback = "inttegro-org.example://stripe-return"
                do {
                    let received = try await adapter.submitStripe(session: session, method: session.paymentMethods[0],
                        reference: reference, returnURL: callback, requiresSecret: !direct)
                    #expect(mismatch == "none" && received == secret)
                } catch PaymentSheetError.checkoutUnavailable { #expect(mismatch != "none") }
                let pay = try #require(await transport.request(for: "/checkout/pay")?.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: pay) as? [String: Any])
                let amount = try #require(body["expected_amount"] as? [String: Any])
                #expect(amount["currency"] as? String == "eur")
                #expect(amount["value"] as? Int == 1250)
                let data = try #require(body["payment_method_data"] as? [String: Any])
                #expect(data["type"] as? String == type)
                #expect(data["stripe"] as? [String: String] == [field: reference, "return_url": callback])
                let token = try #require(body["authentication_token"] as? String)
                #expect(token.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil)
                let read = try #require(await transport.request(for: "/checkout/payment_credentials"))
                #expect(read.value(forHTTPHeaderField: "Idempotency-Key") == nil)
                let credentials = try #require(read.httpBody)
                #expect(try JSONSerialization.jsonObject(with: credentials) as? [String: String] ==
                    ["order_id": "or_test", "authentication_token": token])
                #expect(await transport.request(for: "/checkout/stripe_intent") == nil)
            }
        }
    }

    @Test("An attached card reuses its proof on a transport retry and rotates it on a new attempt")
    func nativeCredentialRetry() async throws {
        let lookup = """
        {"order":{"id":"or_test","status":"requires_payment","payment":{
          "amount":{"value":1250,"currency":"EUR"},"payment_method":{"id":"pm_1","type":"card","card":{"last4":"4242"}},
          "payment_method_types":{"card":{"enabled":true,"stripe":{"publishable_key":"pk_test_example","account_id":"acct_merchant"}}}
        }}}
        """
        let challenge = #"{"order":{"id":"or_test","status":"requires_payment","payment":{"next_action":{"type":"authenticate_payment"}}}}"#
        let credentials = """
        {"payment_credentials":{"provider":"stripe","stripe":{
          "client_secret":"pi_test_secret_example","publishable_key":"pk_test_example","account_id":"acct_merchant"
        }}}
        """
        let transport = SequencedStubTransport(responses: [
            .init(statusCode: 200, body: lookup, headers: [:]),
            .init(statusCode: 503, body: "{}", headers: ["Retry-After": "1"]),
            .init(statusCode: 200, body: challenge, headers: [:]),
            .init(statusCode: 503, body: "{}", headers: ["Retry-After": "1"]),
            .init(statusCode: 200, body: credentials, headers: [:]),
            .init(statusCode: 200, body: #"{"order":{"id":"or_test","status":"paid"}}"#, headers: [:]),
        ])
        let adapter = CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { try await transport.execute($0) },
            retrySleeper: { _ in }
        )
        let session = try await adapter.retrieveCheckout(orderID: "or_test")
        let saved = try #require(session.paymentMethods.first { $0.id == "pm_1" })
        let callback = "inttegro-org.example://stripe-return"
        let secret = try await adapter.submitStripe(session: session, method: saved, reference: nil, returnURL: callback)
        #expect(secret == "pi_test_secret_example")
        let completed = try await adapter.submitStripe(session: session, method: saved, reference: nil, returnURL: callback)
        #expect(completed == nil)
        let requests = await transport.requests
        try #require(requests.map { $0.url?.path } == [
            "/checkout/lookup", "/checkout/pay", "/checkout/pay",
            "/checkout/payment_credentials", "/checkout/payment_credentials", "/checkout/pay",
        ])
        let keys = await transport.idempotencyKeys
        try #require(keys.count == 3)
        #expect(keys[0] == keys[1] && keys[1] != keys[2])
        #expect(requests[1].httpBody == requests[2].httpBody)
        let bodies = try requests.map { request in
            let body = try #require(request.httpBody)
            return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        let token = try #require(bodies[1]["authentication_token"] as? String)
        #expect(bodies[1]["payment_method_id"] as? String == "pm_1")
        #expect(bodies[3] as? [String: String] == ["order_id": "or_test", "authentication_token": token])
        #expect(requests[3].httpBody == requests[4].httpBody)
        let nextToken = try #require(bodies[5]["authentication_token"] as? String)
        #expect(nextToken != token)
    }

    private func makeAdapter(_ transport: StubTransport) -> CheckoutPaymentSheetAdapter {
        CheckoutPaymentSheetAdapter(
            baseURL: URL(string: "https://example.test")!,
            executeRequest: { request in
                try await transport.execute(request)
            }
        )
    }
}

private actor SequencedStubTransport {
    struct Response: Sendable {
        let statusCode: Int
        let body: String
        let headers: [String: String]
    }

    private var responses: [Response]
    private(set) var requests: [URLRequest] = []
    private(set) var idempotencyKeys: [String] = []

    init(responses: [Response]) {
        self.responses = responses
    }

    func execute(_ request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else {
            throw URLError(.badServerResponse)
        }
        if let key = request.value(forHTTPHeaderField: "Idempotency-Key") {
            idempotencyKeys.append(key)
        }
        let next = responses.removeFirst()
        let response = HTTPURLResponse(
            url: url,
            statusCode: next.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: next.headers
        )!
        return (Data(next.body.utf8), response)
    }
}

private actor StubTransport {
    private let responses: [String: Data]
    private var requests: [String: URLRequest] = [:]
    private var keys: [String: [String]] = [:]

    init(responses: [String: String]) {
        self.responses = responses.mapValues { Data($0.utf8) }
    }

    func execute(_ request: URLRequest) throws -> (Data, URLResponse) {
        let path = request.url?.path ?? ""
        requests[path] = request
        if let key = request.value(forHTTPHeaderField: "Idempotency-Key") {
            keys[path, default: []].append(key)
        }
        guard let data = responses[path], let url = request.url else {
            throw URLError(.badServerResponse)
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (data, response)
    }

    func request(for path: String) -> URLRequest? {
        requests[path]
    }

    func idempotencyKeys(for path: String) -> [String] {
        keys[path, default: []]
    }
}
