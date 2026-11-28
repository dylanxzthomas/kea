from concurrent.futures import ThreadPoolExecutor
from datetime import date
from decimal import Decimal
from email.message import Message
from io import BytesIO
import json
from types import SimpleNamespace
from threading import Barrier, Event
import unittest
from unittest.mock import Mock, patch
from urllib.parse import parse_qs, urlsplit

from backend.assistant_runtime import BrokerageSettings, RuntimeConfigurationError
from backend.owner_api import OwnerResearchService
from backend.owner_brokerage import (BROKERAGE_ACTIVITY_ROUTE, BROKERAGE_CONNECT_ROUTE, BROKERAGE_HISTORY_ROUTE,
                                     BROKERAGE_OPTIONS_ROUTE, BROKERAGE_ROUTE, OwnerBrokerage, SnapTradeCommercialReader,
                                     SnapTradePersonalReader, _connection_portal_url, _priority_broker_slugs, _signature,
                                     register_snaptrade_commercial_user)
from tests.test_assistant_api import request as assistant_request
from tests.test_owner_api import TOKEN, request


ACCOUNT = "217c8734-8470-4a3e-a18f-57c3f2ee6601"
DUPLICATE = "217c8734-8470-4a3e-a18f-57c3f2ee6602"
RETIREMENT = "217c8734-8470-4a3e-a18f-57c3f2ee6603"
STOCK = "1ef3a5d3-4a9b-40b2-b8d1-cc35f74d6324"
INSTITUTION = "b6e1a9f0-6e2a-4c37-9b0a-6f1e2d3c4b5a"
CONNECTION = "8b5f262d-4bb9-365d-888a-202bd3b15fa1"
NOW = "2026-11-23T19:00:00Z"
SIGNING_KEY = "test-key"
PORTAL = "https://app.snaptrade.com/snapTrade/redeemToken?token=Fictional+Value%3D&sessionId=" + ACCOUNT


def account(identifier, name, **extras):
    return {"id": identifier, "kind": "investment", "status": "open", "display_name": name,
            "is_paper": False, **extras}


def position(**extras):
    return {"instrument": {"kind": "stock", "id": STOCK, "symbol": "AAPL", "exchange": "XNAS",
                           "description": "Apple Inc."},
            "units": "2.5001", "cost_basis": "112.405", "currency": "USD", "price": "987.1234", **extras}


class BrokerReadChecks(unittest.TestCase):
    def test_commercial_user_credentials_only_reach_scoped_requests(self):
        class Response(BytesIO):
            status = 200
            headers = Message()
        Response.headers["Content-Type"] = "application/json"
        client = SnapTradeCommercialReader("authored-client", SIGNING_KEY, "kea-owner", "user-secret+value=",
                                           monotonic=lambda: 1, unix_time=lambda: 123)

        def receive(req, timeout):
            parsed = urlsplit(req.full_url)
            query = parse_qs(parsed.query)
            self.assertEqual(parsed.hostname, "api.snaptrade.com")
            content = json.loads(req.data) if req.data else None
            self.assertEqual(req.headers["Signature"], _signature(parsed.path, parsed.query, SIGNING_KEY, content=content))
            if parsed.path == "/snapTrade/partners":
                self.assertNotIn("userId", query)
                self.assertNotIn("userSecret", query)
                return Response(b"{}")
            self.assertEqual(query["userId"], ["kea-owner"])
            self.assertEqual(query["userSecret"], ["user-secret+value="])
            if parsed.path == "/accounts/all":
                self.assertEqual((req.method, content), ("GET", None))
                return Response(b'{"results":[]}')
            if parsed.path == "/authorizations":
                self.assertEqual((req.method, content), ("GET", None))
                return Response(b"[]")
            self.assertEqual((req.method, parsed.path, content), ("POST", "/snapTrade/login", {"connectionType": "read"}))
            return Response(json.dumps({"redirectURI": PORTAL}).encode())

        client._opener = Mock()
        client._opener.open.side_effect = receive
        self.assertEqual(client.accounts(deadline=3), [])
        self.assertEqual(client.connections(deadline=3), [])
        self.assertEqual(client._get("/snapTrade/partners", 3), {})
        self.assertEqual(client.connection_portal(deadline=3), PORTAL)
        self.assertNotEqual(client.account_id(ACCOUNT), SnapTradePersonalReader("authored-client", SIGNING_KEY).account_id(ACCOUNT))
        with self.assertRaises(ValueError):
            SnapTradeCommercialReader("authored-client", SIGNING_KEY, "mail@example.com", "user-secret")

    def test_commercial_registration_is_an_explicit_operator_call(self):
        with patch.object(SnapTradePersonalReader, "_fetch", return_value={"userId": "kea-owner", "userSecret": "authored-owner-secret"}) as send:
            self.assertEqual(register_snaptrade_commercial_user("client", SIGNING_KEY, "kea-owner"), "authored-owner-secret")
            self.assertEqual(send.call_args.args[0], "/snapTrade/registerUser")
            self.assertEqual(send.call_args.kwargs["content"], {"userId": "kea-owner"})
            send.return_value["userId"] = "different-user"
            with self.assertRaises(ValueError):
                register_snaptrade_commercial_user("client", SIGNING_KEY, "kea-owner")

    def test_signed_requests_match_the_official_sdk_and_only_reach_reads(self):
        class Response(BytesIO):
            status = 200
            headers = Message()
        Response.headers["Content-Type"] = "application/json"
        client = SnapTradePersonalReader("client+id", SIGNING_KEY, monotonic=lambda: 1, unix_time=lambda: 123)
        def receive(req, timeout):
            parsed = urlsplit(req.full_url)
            query = "clientId=client%2Bid&timestamp=123"
            offset = 100 if "&offset=100&" in parsed.query else 0
            if parsed.path.endswith("/transactions"):
                query += f"&startDate=2026-08-26&endDate=2026-11-23&offset={offset}&limit=100"
            self.assertEqual((req.method, parsed.hostname, parsed.query), ("GET", "api.snaptrade.com", query))
            self.assertEqual(req.headers["Signature"], _signature(parsed.path, query, SIGNING_KEY))
            self.assertEqual(parse_qs(parsed.query)["clientId"], ["client+id"])
            body = {
                "/accounts/all": {"results": []},
                f"/accounts/{ACCOUNT}/positions/all": {"results": [], "data_freshness": {"as_of": NOW}},
                f"/accounts/{ACCOUNT}/balances": [],
                f"/accounts/{ACCOUNT}/balanceHistory": {"currency": "USD", "history": []},
                f"/accounts/{ACCOUNT}/transactions": {"data": [], "pagination": {"offset": offset, "limit": 100, "total": 0}},
            }[parsed.path]
            return Response(json.dumps(body).encode())
        client._opener = Mock()
        client._opener.open.side_effect = receive
        self.assertEqual(client.accounts(deadline=3), [])
        self.assertEqual(client.positions(ACCOUNT, deadline=3), ([], NOW))
        self.assertEqual(client.cash(ACCOUNT, deadline=3), [])
        self.assertEqual(client.value_history(ACCOUNT, deadline=3), ("USD", []))
        self.assertEqual(client.transactions(ACCOUNT, date(2026, 8, 26), date(2026, 11, 23), deadline=3), ([], False))
        self.assertEqual(client.transactions(ACCOUNT, date(2026, 8, 26), date(2026, 11, 23), deadline=3, offset=100),
                         ([], False))
        with self.assertRaises(ValueError):
            client.positions("../orders", deadline=3)
        self.assertEqual(client._opener.open.call_count, 6)

    def test_portal_requests_only_read_access_and_validates_the_provider_url(self):
        class Response(BytesIO):
            status = 200
            headers = Message()
        Response.headers["Content-Type"] = "application/json"
        client = SnapTradePersonalReader("client+id", SIGNING_KEY, monotonic=lambda: 1, unix_time=lambda: 123)

        def receive(req, timeout):
            parsed = urlsplit(req.full_url)
            body = {"connectionType": "read"}
            query = "clientId=client%2Bid&timestamp=123"
            self.assertEqual((req.method, parsed.hostname, parsed.path, parsed.query),
                             ("POST", "api.snaptrade.com", "/snapTrade/login", query))
            self.assertEqual(req.headers["Content-type"], "application/json")
            self.assertEqual(json.loads(req.data), body)
            self.assertEqual(req.headers["Signature"], _signature(parsed.path, query, SIGNING_KEY, content=body))
            return Response(json.dumps({"redirectURI": PORTAL}).encode())

        client._opener = Mock()
        client._opener.open.side_effect = receive
        self.assertEqual(client.connection_portal(deadline=3), PORTAL)
        commercial_portal = PORTAL + "&clientId=Authored&broker=ROBINHOOD&connectionPortalVersion=v4&connectionType=read"
        self.assertEqual(_connection_portal_url(commercial_portal, "ROBINHOOD"), commercial_portal)
        for unsafe in (PORTAL.replace("https://", "http://"), PORTAL.replace(".com/", ".com.example/"),
                       PORTAL.replace(".com/", ".com@other.net/"), PORTAL.replace(".com/", ".com:443/"),
                       PORTAL.replace("redeemToken", "forward"), PORTAL + "#", PORTAL + "&token=duplicate",
                       PORTAL + "&customRedirect=https://other.net", PORTAL.replace("Value", "%0A"),
                       PORTAL.replace("+", "%20"), commercial_portal.replace("connectionType=read", "connectionType=trade"),
                       PORTAL + "&connectionType=read&connectionType=trade"):
            with self.assertRaises(ValueError):
                _connection_portal_url(unsafe)

    def test_private_portal_is_explicit_and_temporarily_refreshes_accounts(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = []
        reader.connection_portal.return_value = PORTAL
        clock = [1]
        owner = OwnerResearchService(Mock(), owner_inspection=True, now=lambda: NOW)
        service = SimpleNamespace(owner=owner, listing_watch=None)
        route = BROKERAGE_CONNECT_ROUTE
        self.assertEqual(assistant_request(service, route, method="POST", body={})[1]["status"], "not_configured")
        owner.brokerage = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)
        self.assertEqual(assistant_request(service, route, method="POST", body={}, authorization=False)[0], 401)
        self.assertEqual(assistant_request(service, route)[0], 404)
        self.assertEqual(assistant_request(service, route, method="POST", body={"connectionType": "trade"})[0], 400)
        self.assertEqual(assistant_request(service, route + "?broker=test", method="POST", body={})[0], 400)
        reader.connection_portal.assert_not_called()
        self.assertEqual(assistant_request(service, BROKERAGE_ROUTE)[1]["accounts"], [])
        clock[0] += 16
        status, result, headers = assistant_request(service, route, method="POST", body={})
        self.assertEqual((status, result), (200, {"schema_version": "brokerage-connect-v1", "status": "available", "portal_url": PORTAL}))
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual(assistant_request(service, route, method="POST", body={})[1]["status"], "try_again")
        reader.connection_portal.assert_called_once()
        reader.accounts.return_value = [account(ACCOUNT, "Main")]
        reader.positions.return_value = ([], None)
        reader.cash.return_value = []
        self.assertEqual(assistant_request(service, BROKERAGE_ROUTE)[1]["accounts"][0]["name"], "Main")
        self.assertEqual(reader.accounts.call_count, 2)

    def test_priority_choices_use_the_current_personal_entitlements_and_signed_read_only_portal(self):
        def option(name, slug, **changes):
            return {"name": name, "slug": slug, "enabled": True, "has_reporting": True, **changes}

        metadata = {"can_access_holdings": True, "allowed_brokerages": [
            option("Robinhood", "ROBINHOOD"), option("Schwab Read-Only", "TEST_SCHWAB_RO"),
            option("Fidelity Investments", "FIDELITY", enabled=False), option("Robinhood", "ROBINHOOD_AGENTIC"),
            option("American Fidelity", "OTHER"), option("Charles Schwab Trading", "SCHWAB_TRADING"),
        ]}
        self.assertEqual(_priority_broker_slugs(metadata), {"robinhood": "ROBINHOOD", "schwab": "TEST_SCHWAB_RO"})
        self.assertEqual(_priority_broker_slugs({**metadata, "can_access_holdings": False}), {})
        conflicting = metadata["allowed_brokerages"] + [option("Schwab", "SCHWAB_AMBIGUOUS")]
        self.assertEqual(_priority_broker_slugs({**metadata, "allowed_brokerages": conflicting}), {"robinhood": "ROBINHOOD"})

        client = SnapTradePersonalReader("test-client", SIGNING_KEY)
        client._get = Mock(return_value=metadata)
        proper = PORTAL + "&broker=ROBINHOOD"
        client._fetch = Mock(return_value={"redirectURI": proper})
        self.assertEqual(client.priority_brokers(deadline=3)["robinhood"], "ROBINHOOD")
        client._get.assert_called_once_with("/snapTrade/partners", 3)
        self.assertEqual(client.connection_portal(deadline=3, broker="ROBINHOOD"), proper)
        client._fetch.assert_called_once_with("/snapTrade/login", 3, content={"connectionType": "read", "broker": "ROBINHOOD"})
        for wrong in (PORTAL, PORTAL + "&broker=FIDELITY"):
            with self.assertRaises(ValueError):
                _connection_portal_url(wrong, "ROBINHOOD")

    def test_broker_option_read_and_named_link_never_accept_a_caller_provider_slug(self):
        owner = OwnerResearchService(Mock(), owner_inspection=True, now=lambda: NOW)
        service = SimpleNamespace(owner=owner, listing_watch=None)
        self.assertEqual(request(owner, BROKERAGE_OPTIONS_ROUTE)[1],
                         {"schema_version": "brokerage-options-v1", "status": "not_configured", "allowed": []})
        reader = Mock()
        reader.priority_brokers.return_value = {"robinhood": "ROBINHOOD", "fidelity": "TEST_FIDELITY"}
        reader.connection_portal.return_value = PORTAL + "&broker=ROBINHOOD"
        owner.brokerage = OwnerBrokerage(reader, monotonic=lambda: 3, now=lambda: NOW)
        self.assertEqual(request(owner, BROKERAGE_OPTIONS_ROUTE, headers=[])[0], 401)
        self.assertEqual(request(owner, BROKERAGE_OPTIONS_ROUTE + "?broker=anything")[0], 400)
        reader.priority_brokers.assert_not_called()
        status, result, _ = request(owner, BROKERAGE_OPTIONS_ROUTE)
        self.assertEqual((status, result["status"], result["allowed"]), (200, "available", ["robinhood", "fidelity"]))
        route = BROKERAGE_CONNECT_ROUTE
        for bad in ({"broker": "ROBINHOOD"}, {"broker": "schwab-trading"}, {"broker": "robinhood", "connectionType": "trade"}, {"broker": []}):
            self.assertEqual(assistant_request(service, route, method="POST", body=bad)[0], 400)
        self.assertEqual(assistant_request(service, route, method="POST", body={"broker": "schwab"})[1]["status"], "unavailable")
        reader.connection_portal.assert_not_called()
        self.assertEqual(assistant_request(service, route, method="POST", body={"broker": "robinhood"})[1]["status"], "available")
        reader.priority_brokers.assert_called_once()
        reader.connection_portal.assert_called_once_with(deadline=13, broker="ROBINHOOD")

    def test_snapshot_keeps_accounts_separate_and_independent_timestamps(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        same_account = {"institution_id": INSTITUTION, "institution_account_id": "internal-only"}
        reader.accounts.return_value = [
            account(ACCOUNT, "Main", sync_status={"positions": "2026-11-20 18:32:00+00:00"}, **same_account),
            account(DUPLICATE, "Brokerage", sync_status={"positions": "2026-11-23T18:00:00Z",
                                                         "balances": "2026-11-22T18:00:00Z"},
                    net_value={"amount": Decimal("5024.650"), "currency": "USD"}, **same_account),
            account(RETIREMENT, "Retirement", net_value={"amount": "20.00", "currency": None}),
            {**account(ACCOUNT, "Paper simulator"), "is_paper": True},
            {**account(ACCOUNT, "Bank account"), "kind": "deposit"},
        ]
        unsupported = position(cash_equivalent=True)
        adr = {"instrument": {"id": ACCOUNT, "kind": "adr", "symbol": "TSM", "exchange": "XNYS"},
               "units": "-1.25", "currency": "USD", "cost_basis": None, "price": "24.25"}
        reader.positions.side_effect = [([position(), adr, unsupported], "2026-11-23T18:30:00Z"), ValueError()]
        reader.cash.side_effect = [[{"currency": {"code": "USD"}, "cash": Decimal("-100.05")},
                                   {"currency": {"code": "CAD"}, "cash": None}], []]
        clock = [1]
        provider = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)
        result = provider.read()
        self.assertEqual(result["schema_version"], "brokerage-portfolio-v1")
        self.assertEqual(result["retrieved_at"], NOW)
        main, retirement = result["accounts"]
        self.assertEqual((main["name"], retirement["name"]), ("Brokerage", "Retirement"))
        self.assertEqual(main["positions_as_of"], "2026-11-23T18:30:00Z")
        self.assertEqual(main["cash_as_of"], "2026-11-22T18:00:00Z")
        self.assertEqual(main["unsupported_positions"], 1)
        self.assertEqual(main["positions"][0]["average_cost"], "112.405")
        self.assertEqual(main["positions"][0]["quantity"], "2.5001")
        self.assertEqual(main["positions"][0]["reported_market_value"], "2467.90721234")
        self.assertEqual(main["positions"][1]["quantity"], "-1.25")
        self.assertEqual(main["positions"][1]["reported_market_value"], "-30.3125")
        self.assertIsNone(main["positions"][1]["average_cost"])
        self.assertEqual(main["reported_net_value"], {"amount": "5024.650", "currency": "USD",
                                                     "as_of": "2026-11-22T18:00:00Z"})
        self.assertIsNone(retirement["reported_net_value"])
        self.assertEqual(main["cash"], [{"currency": "CAD", "amount": None}, {"currency": "USD", "amount": "-100.05"}])
        self.assertIsNone(retirement["positions"])
        self.assertEqual(retirement["cash"], [])
        serialized = json.dumps(result)
        for private in (DUPLICATE, RETIREMENT, INSTITUTION, "internal-only", "987.1234", SIGNING_KEY):
            self.assertNotIn(private, serialized)
        self.assertEqual(provider.read(), result)
        reader.accounts.assert_called_once()
        clock[0] += 600
        reader.accounts.side_effect = ValueError()
        expired = provider.read()
        self.assertEqual(expired["status"], "unavailable")
        self.assertEqual(expired["accounts"], [])

    def test_snapshot_positions_and_cash_overlap_with_independent_failures(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = [account(ACCOUNT, "Brokerage", connection_id=CONNECTION)]
        barrier = Barrier(3, timeout=3)

        def positions(raw_id, *, deadline):
            self.assertEqual((raw_id, deadline), (ACCOUNT, 11))
            barrier.wait()
            return [position()], NOW

        def cash(raw_id, *, deadline):
            self.assertEqual((raw_id, deadline), (ACCOUNT, 11))
            barrier.wait()
            raise ValueError("Cash temporarily unavailable.")

        def connections(*, deadline):
            self.assertEqual(deadline, 2.5)
            barrier.wait()
            return [{"id": CONNECTION, "disabled": False}]

        reader.positions.side_effect = positions
        reader.cash.side_effect = cash
        reader.connections.side_effect = connections
        service = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW)
        result = service.read()
        self.assertEqual(result["status"], "available")
        broker, = result["accounts"]
        self.assertEqual(broker["positions"][0]["ticker"], "AAPL")
        self.assertEqual(broker["positions_as_of"], NOW)
        self.assertIsNone(broker["cash"])
        self.assertIsNone(broker["cash_as_of"])
        self.assertEqual(broker["connection_status"], "active")
        self.assertEqual(service.read(), result)
        reader.positions.assert_called_once()
        reader.cash.assert_called_once()
        reader.connections.assert_called_once()

    def test_connection_health_is_bound_to_the_exact_account_and_optional(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = [
            account(ACCOUNT, "Brokerage", connection_id=CONNECTION),
            account(RETIREMENT, "Retirement", connection_id=INSTITUTION),
        ]
        reader.positions.return_value = ([position()], NOW)
        reader.cash.return_value = []

        disabled = {"id": CONNECTION, "disabled": True, "type": "read"}
        active = {"id": INSTITUTION, "disabled": False, "type": "read"}
        for records, first, second in (
            ([disabled, active], "needs_reconnect", "active"),
            ([{**disabled, "type": "trade"}, active], "disconnected", "active"),
            ([disabled, {**disabled, "disabled": False}, active], None, "active"),
            ([{**disabled, "disabled": "false"}], None, None),
            (ValueError("Provider status unavailable."), None, None),
        ):
            with self.subTest(first=first, second=second):
                reader.connections.side_effect = None
                if isinstance(records, Exception):
                    reader.connections.side_effect = records
                else:
                    reader.connections.return_value = records
                result = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW).read()
                self.assertEqual(result["status"], "available")
                self.assertEqual([item.get("connection_status") for item in result["accounts"]], [first, second])
                self.assertTrue(all(item["positions"] for item in result["accounts"]))
                serialized = json.dumps(result)
                self.assertNotIn(CONNECTION, serialized)
                self.assertNotIn(INSTITUTION, serialized)

    def test_reconnect_requires_a_disabled_read_only_connection_for_the_opaque_account(self):
        client = SnapTradePersonalReader("test-client", SIGNING_KEY)
        with patch.object(client, "_fetch", return_value={"redirectURI": PORTAL}) as send:
            self.assertEqual(client.connection_portal(deadline=3, reconnect=CONNECTION), PORTAL)
            send.assert_called_once_with("/snapTrade/login", 3, content={"connectionType": "read", "reconnect": CONNECTION})
            with self.assertRaises(ValueError):
                client.connection_portal(deadline=3, reconnect=CONNECTION, broker="ROBINHOOD")
        reader = Mock()
        reader.account_id = client.account_id
        reader.accounts.return_value = [account(ACCOUNT, "Main", connection_id=CONNECTION)]
        reader.connection_portal.return_value = PORTAL
        owner = OwnerResearchService(Mock(), owner_inspection=True, now=lambda: NOW)
        owner.brokerage = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW)
        service = SimpleNamespace(owner=owner, listing_watch=None)
        route = BROKERAGE_CONNECT_ROUTE
        selection = {"account": client.account_id(ACCOUNT)}
        self.assertEqual(assistant_request(service, route, method="POST", body=selection, authorization=False)[0], 401)
        for invalid in ({"account": CONNECTION}, {**selection, "broker": "robinhood"}, {"reconnect": CONNECTION}):
            self.assertEqual(assistant_request(service, route, method="POST", body=invalid)[0], 400)
        self.assertEqual(assistant_request(service, route, method="POST", body={"account": "a" * 64})[1]["status"], "unavailable")
        for row in ({"id": CONNECTION, "disabled": False, "type": "read"},
                    {"id": CONNECTION, "disabled": True, "type": "trade"},
                    {"id": INSTITUTION, "disabled": True, "type": "read"}):
            reader.connections.return_value = [row]
            self.assertEqual(assistant_request(service, route, method="POST", body=selection)[1]["status"], "unavailable")
        reader.connection_portal.assert_not_called()
        reader.connections.return_value = [{"id": CONNECTION, "disabled": True, "type": "read"}]
        status, receipt, headers = assistant_request(service, route, method="POST", body=selection)
        self.assertEqual((status, receipt["status"], receipt["portal_url"]), (200, "available", PORTAL))
        self.assertIn(b"Cache-Control: no-store", headers)
        reader.connection_portal.assert_called_once_with(deadline=11, reconnect=CONNECTION)
        self.assertEqual(assistant_request(service, route, method="POST", body=selection)[1]["status"], "try_again")

    def test_empty_account_cache_expires_after_personal_dashboard_link(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.side_effect = [[], [account(ACCOUNT, "Brokerage")]]
        reader.positions.return_value = ([], NOW)
        reader.cash.return_value = []
        clock = [60]
        data = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)
        self.assertEqual(data.read()["accounts"], [])
        clock[0] += 14
        self.assertEqual(data.read()["accounts"], [])
        reader.accounts.assert_called_once()
        clock[0] += 1
        self.assertEqual(len(data.read()["accounts"]), 1)
        self.assertEqual(reader.accounts.call_count, 2)
        clock[0] += 15
        self.assertEqual(len(data.read()["accounts"]), 1)
        self.assertEqual(reader.accounts.call_count, 2)

    def test_partial_account_snapshot_retries_while_healthy_snapshots_keep_the_long_cache(self):
        for missing in ("positions", "cash"):
            with self.subTest(missing=missing):
                reader = Mock()
                reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
                reader.accounts.return_value = [account(ACCOUNT, "Brokerage")]
                reader.positions.return_value = ([], NOW)
                reader.cash.return_value = []
                field = getattr(reader, missing)
                field.side_effect = [ValueError("Temporary provider problem."), field.return_value]
                clock = [60]
                data = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)

                first = data.read()["accounts"][0]
                self.assertIsNone(first[missing])
                clock[0] += 29
                self.assertEqual(data.read()["accounts"][0], first)
                reader.accounts.assert_called_once()
                clock[0] += 1
                recovered = data.read()["accounts"][0]
                self.assertEqual(recovered["positions"], [])
                self.assertEqual(recovered["cash"], [])
                clock[0] += 599
                self.assertEqual(data.read()["accounts"][0], recovered)
                self.assertEqual(reader.accounts.call_count, 2)

    def test_owner_route_requires_auth_and_supports_old_reader_without_credentials(self):
        reader = Mock()
        reader.accounts.return_value = []
        data = OwnerBrokerage(reader, now=lambda: NOW)
        owner = OwnerResearchService(Mock(), owner_inspection=True, brokerage=data)
        self.assertEqual(request(owner, BROKERAGE_ROUTE, headers=[])[0], 401)
        self.assertEqual(request(owner, BROKERAGE_ROUTE, method="POST")[0], 405)
        self.assertEqual(request(owner, BROKERAGE_ROUTE + "?other=account")[0], 400)
        reader.accounts.assert_not_called()
        status, value, headers = request(owner, BROKERAGE_ROUTE, headers=["Authorization: Bearer " + TOKEN])
        self.assertEqual(status, 200)
        self.assertEqual(value, {"schema_version": "brokerage-portfolio-v1", "status": "available", "source": "SnapTrade",
                                 "retrieved_at": NOW, "accounts": []})
        self.assertIn(b"Cache-Control: no-store", headers)
        no_config = OwnerResearchService(Mock(), owner_inspection=True)
        status, value, _ = request(no_config, BROKERAGE_ROUTE)
        self.assertEqual((status, value["status"], value["source"]), (200, "not_configured", None))

    def test_account_history_keeps_source_day_currency_and_opaque_identity(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = [account(ACCOUNT, "Main"), account(RETIREMENT, "Retirement", kind="investment")]
        reader.value_history.return_value = ("CAD", [
            {"date": "2026-11-23T00:00:00.000Z", "total_value": "26.123"},
            {"date": "2025-10-01", "total_value": "900"},
            {"date": "2026-11-01", "total_value": "-5.09"},
        ])
        clock = [1]
        service = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)
        owner = OwnerResearchService(Mock(), owner_inspection=True, brokerage=service)
        opaque = reader.account_id(ACCOUNT)
        route = BROKERAGE_HISTORY_ROUTE + "?account="
        self.assertEqual(request(owner, route + opaque, headers=[])[0], 401)
        self.assertEqual(request(owner, route + ACCOUNT)[0], 400)
        reader.accounts.assert_not_called()
        self.assertEqual(request(owner, route + "c" * 64)[1]["status"], "account_unavailable")
        reader.value_history.assert_not_called()
        status, result, headers = request(owner, route + opaque)
        self.assertEqual(status, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual((result["account_id"], result["status"], result["currency"], result["retrieved_at"]),
                         (opaque, "available", "CAD", NOW))
        self.assertEqual(result["points"], [{"date": "2026-11-01", "value": "-5.09"}, {"date": "2026-11-23", "value": "26.123"}])
        self.assertNotIn(ACCOUNT, json.dumps(result))
        self.assertEqual(request(owner, route + opaque)[1], result)
        reader.value_history.assert_called_once()
        self.assertEqual(reader.value_history.call_args.args, (ACCOUNT,))
        clock[0] += 601
        reader.value_history.return_value = ("CAD", [{"date": "2026-11-14", "total_value": "24"}])
        replacement = request(owner, route + opaque)[1]
        self.assertEqual(replacement["points"], [{"date": "2026-11-14", "value": "24"}])

    def test_activity_reads_only_the_selected_account_and_returns_private_signed_amounts(self):
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader = Mock(account_id=signing.account_id, activity_id=signing.activity_id)
        reader.accounts.return_value = [
            account(ACCOUNT, "Main", sync_status={"transactions": {
                "last_successful_sync": "2026-11-22", "initial_sync_completed": False, "first_transaction_date": "2025-10-21"
            }}),
            account(RETIREMENT, "Retirement", sync_status={"transactions": {
                "last_successful_sync": "2026-11-24", "initial_sync_completed": "false"
            }}),
        ]
        reader.transactions.return_value = ([
            {"transaction_id": "private-stock-trade", "type": "BUY", "units": "0.25",
             "instrument": {"kind": "stock", "symbol": "AAPL", "raw_symbol": "AAPL", "currency": "USD"},
             "date": "2026-11-22T18:05:00-05:00", "amount": "-73.125",
             "priced_in": {"kind": "cash", "code": "EUR"}, "description": "private brokerage description"},
            {"transaction_id": "private-option-trade", "instrument": {"kind": "option", "raw_symbol": "ABC"},
             "type": "SELL_TO_OPEN", "date": "2026-11-23", "amount": "18.25", "priced_in": {"kind": "cash", "code": "CAD"}},
            {"transaction_id": "private-undated-fee", "type": "FEE", "date": None, "amount": "-5"},
        ], False)
        owner = OwnerResearchService(Mock(), owner_inspection=True,
                                     brokerage=OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW))
        opaque = signing.account_id(ACCOUNT)
        route = BROKERAGE_ACTIVITY_ROUTE + "?account="
        self.assertEqual(request(owner, route + opaque, headers=[])[0], 401)
        self.assertEqual(request(owner, route + ACCOUNT)[0], 400)
        self.assertEqual(request(owner, route + opaque + "&offset=0")[0], 400)
        self.assertEqual(request(owner, route + "b" * 64)[1]["status"], "account_unavailable")
        reader.transactions.assert_not_called()

        status, result, headers = request(owner, route + opaque)
        self.assertEqual(status, 200)
        self.assertIn(b"Cache-Control: no-store", headers)
        self.assertEqual((result["account_id"], result["status"], result["start_date"], result["end_date"], result["has_more"]),
                         (opaque, "available", "2026-08-26", "2026-11-23", False))
        self.assertEqual(result["synchronization"], {"synced_through": "2026-11-22", "initial_sync_completed": False})
        self.assertNotIn("2025-10-21", json.dumps(result))
        self.assertEqual(result["transactions"], [
            {"id": signing.activity_id(ACCOUNT, "provider:private-option-trade"), "date": "2026-11-23", "kind": "sell",
             "ticker": None, "is_option": True, "currency": "CAD", "amount": "18.25", "units": None},
            {"id": signing.activity_id(ACCOUNT, "provider:private-stock-trade"), "date": "2026-11-22", "kind": "buy",
             "ticker": "AAPL", "is_option": False, "currency": "EUR", "amount": "-73.125", "units": "0.25"},
            {"id": signing.activity_id(ACCOUNT, "provider:private-undated-fee"), "date": None, "kind": "fee",
             "ticker": None, "is_option": False, "currency": None, "amount": None, "units": None},
        ])
        self.assertNotIn(ACCOUNT, json.dumps(result))
        self.assertNotIn("private brokerage description", json.dumps(result))
        self.assertEqual(request(owner, route + opaque)[1], result)
        self.assertEqual(reader.transactions.call_args.args, (ACCOUNT, date(2026, 8, 26), date(2026, 11, 23)))
        reader.transactions.assert_called_once()
        reader.value_history.assert_not_called()
        other = request(owner, route + reader.account_id(RETIREMENT))[1]
        self.assertNotIn("synchronization", other)

    def test_activity_pins_the_window_pages_only_one_account_and_respects_known_history(self):
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader = Mock(account_id=signing.account_id, activity_id=signing.activity_id)
        reader.accounts.return_value = [account(ACCOUNT, "Main", sync_status={"transactions": {
            "initial_sync_completed": True, "last_successful_sync": "2026-11-22", "first_transaction_date": "2026-07-01",
        }})]

        def page(raw_id, start, end, *, deadline, offset):
            self.assertEqual(raw_id, ACCOUNT)
            rows = [{"transaction_id": None, "date": end.isoformat(), "type": "DIVIDEND"}]
            return (rows * 100, True) if offset == 0 and end == date(2026, 11, 23) else (rows, False)

        reader.transactions.side_effect = page
        owner = OwnerResearchService(Mock(), owner_inspection=True,
                                     brokerage=OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW))
        route = BROKERAGE_ACTIVITY_ROUTE + "?account=" + signing.account_id(ACCOUNT)
        default = request(owner, route)[1]
        self.assertEqual(default["pagination"], {"offset": 0, "previous_window_end": "2026-08-25"})
        self.assertTrue(default["has_more"])

        older_page_route = route + "&through=2026-11-23&offset=100"
        older_page = request(owner, older_page_route)[1]
        self.assertEqual(reader.transactions.call_args.args, (ACCOUNT, date(2026, 8, 26), date(2026, 11, 23)))
        self.assertEqual(reader.transactions.call_args.kwargs["offset"], 100)
        self.assertEqual(older_page["pagination"], {"offset": 100, "previous_window_end": "2026-08-25"})
        self.assertFalse(older_page["has_more"])
        self.assertNotIn(older_page["transactions"][0]["id"], {row["id"] for row in default["transactions"]})

        previous_window = request(owner, route + "&through=2026-08-25")[1]
        self.assertEqual(previous_window["pagination"], {"offset": 0, "previous_window_end": None})
        self.assertEqual(previous_window["end_date"], "2026-08-25")
        self.assertEqual(previous_window["synchronization"]["synced_through"], "2026-11-22")
        self.assertEqual(request(owner, older_page_route)[1], older_page)
        self.assertEqual(reader.transactions.call_count, 3)
        for suffix in ("&offset=100", "&through=2026-12-01", "&through=2026-09-31", "&through=0001-01-02",
                       "&through=2026-08-25&offset=101", "&through=2026-08-25&offset=3000000000",
                       "&through=2026-08-25&through=2026-07-25", "&through=2026-08-25&extra=1"):
            with self.subTest(suffix=suffix):
                self.assertEqual(request(owner, route + suffix)[0], 400)
        self.assertEqual(reader.transactions.call_count, 3)

    def test_activity_preserves_rows_with_a_shared_brokerage_reference(self):
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader = Mock(account_id=signing.account_id, activity_id=signing.activity_id)
        reader.accounts.return_value = [account(ACCOUNT, "Main")]
        amount_unit = {"kind": "cash", "code": "USD"}
        trade = {"transaction_id": "trade", "date": "2026-11-23", "type": "BUY",
                 "amount": "-100", "priced_in": amount_unit, "units": "1"}
        fee = {**trade, "type": "FEE", "amount": "-2.10", "units": None}
        reader.transactions.return_value = ([trade, fee, fee], False)
        service = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW)
        result = service.activity(signing.account_id(ACCOUNT))
        self.assertEqual(result["status"], "available")
        rows = result["transactions"]
        self.assertEqual([(row["kind"], row["amount"]) for row in rows],
                         [("buy", "-100"), ("fee", "-2.10"), ("fee", "-2.10")])
        self.assertEqual(len({row["id"] for row in rows}), 3)
        self.assertEqual(rows[0]["id"], signing.activity_id(ACCOUNT, "provider:trade"))
        self.assertEqual(result, service.activity(signing.account_id(ACCOUNT)))

    def test_activity_rejects_invalid_reference_and_outside_window_rows_and_handles_absent_provider(self):
        reader = Mock()
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader.account_id, reader.activity_id = signing.account_id, signing.activity_id
        reader.accounts.return_value = [account(ACCOUNT, "Main"), account(RETIREMENT, "Retirement")]
        service = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW)
        trade = {"transaction_id": "trade", "date": "2026-11-23", "type": "BUY"}
        reader.transactions.return_value = ([{**trade, "transaction_id": {"id": "trade"}}], False)
        self.assertEqual(service.activity(reader.account_id(ACCOUNT))["status"], "unavailable")
        reader.transactions.return_value = ([{**trade, "date": "2026-08-25"}], False)
        self.assertEqual(service.activity(reader.account_id(RETIREMENT))["status"], "unavailable")
        owner = OwnerResearchService(Mock(), owner_inspection=True)
        _, unconfigured, _ = request(owner, BROKERAGE_ACTIVITY_ROUTE + "?account=" + reader.account_id(ACCOUNT))
        self.assertEqual((unconfigured["status"], unconfigured["source"], unconfigured["transactions"]),
                         ("not_configured", None, []))

    def test_activity_preserves_distinct_rows_without_ids_and_keeps_nonfiat_amounts_out(self):
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader = Mock(account_id=signing.account_id, activity_id=signing.activity_id)
        reader.accounts.return_value = [account(ACCOUNT, "Main")]
        report = {
            "transaction_id": None, "date": "2026-11-22T21:30:00-05:00", "type": "BUY",
            "instrument": {"kind": "crypto", "raw_symbol": "BTC"},
            "priced_in": {"kind": "crypto", "code": "USD"}, "amount": "-10", "units": "0.5",
        }
        reader.transactions.return_value = ([report, report], False)
        result = OwnerBrokerage(reader, monotonic=lambda: 1, now=lambda: NOW).activity(signing.account_id(ACCOUNT))
        self.assertEqual(result["status"], "available")
        self.assertEqual([row["date"] for row in result["transactions"]], ["2026-11-23", "2026-11-23"])
        self.assertEqual(len({row["id"] for row in result["transactions"]}), 2)
        for row in result["transactions"]:
            self.assertIsNone(row["ticker"])
            self.assertIsNone(row["amount"])
            self.assertIsNone(row["currency"])
            self.assertEqual(row["units"], "0.5")

    def test_account_history_rejects_conflicting_rows_and_shows_missing_capability(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = [account(ACCOUNT, "Main")]
        reader.value_history.return_value = ("USD", [{"date": "2026-11-01", "total_value": "25"},
                                                      {"date": "2026-11-01", "total_value": "26"}])
        data = OwnerBrokerage(reader, now=lambda: NOW)
        account_id = reader.account_id(ACCOUNT)
        observed = data.history(account_id)
        self.assertEqual((observed["status"], observed["retrieved_at"], observed["points"]), ("unavailable", None, []))
        local = OwnerResearchService(Mock(), owner_inspection=True)
        self.assertEqual(request(local, BROKERAGE_HISTORY_ROUTE + "?account=" + account_id)[1]["status"], "not_configured")

    def test_active_history_requests_and_caches_are_independent_per_account(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        reader.accounts.return_value = [account(ACCOUNT, "Main"), account(RETIREMENT, "Retirement")]
        started = Event()
        release = Event()

        def read_history(raw_id, *, deadline):
            if raw_id == ACCOUNT:
                started.set()
                self.assertTrue(release.wait(timeout=2))
            return ("USD" if raw_id == ACCOUNT else "CAD", [{"date": "2026-11-23", "total_value": "25"}])

        reader.value_history.side_effect = read_history
        data = OwnerBrokerage(reader, now=lambda: NOW)
        main, retirement = [reader.account_id(raw_id) for raw_id in (ACCOUNT, RETIREMENT)]
        with ThreadPoolExecutor(max_workers=1) as worker:
            pending = worker.submit(data.history, main)
            try:
                self.assertTrue(started.wait(timeout=2))
                self.assertEqual(data.history(main)["status"], "unavailable")
                second = data.history(retirement)
                self.assertEqual((second["status"], second["currency"]), ("available", "CAD"))
            finally:
                release.set()
            first = pending.result(timeout=2)
        self.assertEqual((first["status"], first["currency"]), ("available", "USD"))
        self.assertEqual(data.history(retirement), second)
        self.assertEqual(data.history(main), first)
        self.assertEqual(reader.value_history.call_count, 2)

    def test_confirmed_removal_clears_cached_and_in_flight_account_reads(self):
        signing = SnapTradePersonalReader("test-client", SIGNING_KEY)
        reader = Mock(account_id=signing.account_id, activity_id=signing.activity_id)
        brokerage = account(ACCOUNT, "Main")
        retirement = account(RETIREMENT, "Retirement")
        reader.accounts.return_value = [brokerage, retirement]
        reader.positions.return_value = ([position()], NOW)
        reader.cash.return_value = []
        reader.value_history.return_value = ("USD", [{"date": "2026-11-22", "total_value": "25"}])
        reader.transactions.return_value = ([], False)
        clock = [1]
        service = OwnerBrokerage(reader, monotonic=lambda: clock[0], now=lambda: NOW)
        removed, retained = [signing.account_id(raw_id) for raw_id in (ACCOUNT, RETIREMENT)]
        self.assertEqual(len(service.read()["accounts"]), 2)

        clock[0] = 201
        prior_end = date(2026, 11, 22)
        self.assertEqual(service.history(removed)["status"], "available")
        retained_history = service.history(retained)
        self.assertEqual(service.activity(removed, end=prior_end)["status"], "empty")
        started, release = Event(), Event()

        def transactions(raw_id, start, end, *, deadline, offset):
            self.assertEqual(raw_id, ACCOUNT)
            started.set()
            self.assertTrue(release.wait(timeout=2))
            return [], False

        clock[0] = 602
        reader.transactions.side_effect = transactions
        with ThreadPoolExecutor(max_workers=1) as worker:
            pending = worker.submit(service.activity, removed)
            try:
                self.assertTrue(started.wait(timeout=2))
                reader.accounts.return_value = [retirement]
                self.assertEqual([item["id"] for item in service.read()["accounts"]], [retained])
            finally:
                release.set()
            self.assertEqual(pending.result(timeout=2)["status"], "account_unavailable")

        self.assertEqual(service.history(removed)["status"], "account_unavailable")
        self.assertEqual(service.activity(removed, end=prior_end)["status"], "account_unavailable")
        self.assertEqual(service.history(retained), retained_history)
        self.assertEqual(reader.value_history.call_count, 2)
        self.assertEqual(reader.transactions.call_count, 2)

    def test_dedicated_credential_variable_names_and_values(self):
        settings = BrokerageSettings("BROKER_CLIENT", "BROKER_KEY")
        self.assertIsNone(settings.owner_brokerage({}, other_credentials=()))
        self.assertIsNone(settings.owner_brokerage({"BROKER_CLIENT": "abc", "BROKER_KEY": "model-secret"},
                                                     other_credentials=("model-secret",)))
        self.assertIsInstance(settings.owner_brokerage({"BROKER_CLIENT": "abc", "BROKER_KEY": "broker-secret"},
                                                        other_credentials=()), OwnerBrokerage)
        with self.assertRaises(RuntimeConfigurationError):
            BrokerageSettings("BROKER_CLIENT", "OWNER_RESEARCH_TOKEN")
