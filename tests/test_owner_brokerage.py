from decimal import Decimal
from email.message import Message
from io import BytesIO
import json
import unittest
from unittest.mock import Mock
from urllib.parse import parse_qs, urlsplit

from backend.assistant_runtime import BrokerageSettings, RuntimeConfigurationError
from backend.owner_api import OwnerResearchService
from backend.owner_brokerage import BROKERAGE_ROUTE, OwnerBrokerage, SnapTradePersonalReader, _signature
from tests.test_owner_api import TOKEN, request


ACCOUNT = "217c8734-8470-4a3e-a18f-57c3f2ee6601"
DUPLICATE = "217c8734-8470-4a3e-a18f-57c3f2ee6602"
RETIREMENT = "217c8734-8470-4a3e-a18f-57c3f2ee6603"
STOCK = "1ef3a5d3-4a9b-40b2-b8d1-cc35f74d6324"
INSTITUTION = "b6e1a9f0-6e2a-4c37-9b0a-6f1e2d3c4b5a"
NOW = "2026-11-23T19:00:00Z"
SIGNING_KEY = "test-key"


def account(identifier, name, **extras):
    return {"id": identifier, "kind": "investment", "status": "open", "display_name": name,
            "is_paper": False, **extras}


def position(**extras):
    return {"instrument": {"kind": "stock", "id": STOCK, "symbol": "AAPL", "exchange": "XNAS",
                           "description": "Apple Inc."},
            "units": "2.5001", "cost_basis": "112.405", "currency": "USD", "price": "987.1234", **extras}


class BrokerReadChecks(unittest.TestCase):
    def test_signed_requests_match_the_official_sdk_and_only_reach_reads(self):
        class Response(BytesIO):
            status = 200
            headers = Message()
        Response.headers["Content-Type"] = "application/json"
        client = SnapTradePersonalReader("client+id", SIGNING_KEY, monotonic=lambda: 1, unix_time=lambda: 123)
        def receive(req, timeout):
            parsed = urlsplit(req.full_url)
            query = "clientId=client%2Bid&timestamp=123"
            self.assertEqual((req.method, parsed.hostname, parsed.query), ("GET", "api.snaptrade.com", query))
            self.assertEqual(req.headers["Signature"], _signature(parsed.path, query, SIGNING_KEY))
            self.assertEqual(parse_qs(parsed.query), {"clientId": ["client+id"], "timestamp": ["123"]})
            body = {
                "/accounts/all": {"results": []},
                f"/accounts/{ACCOUNT}/positions/all": {"results": [], "data_freshness": {"as_of": NOW}},
                f"/accounts/{ACCOUNT}/balances": [],
            }[parsed.path]
            return Response(json.dumps(body).encode())
        client._opener = Mock()
        client._opener.open.side_effect = receive
        self.assertEqual(client.accounts(deadline=3), [])
        self.assertEqual(client.positions(ACCOUNT, deadline=3), ([], NOW))
        self.assertEqual(client.cash(ACCOUNT, deadline=3), [])
        with self.assertRaises(ValueError):
            client.positions("../orders", deadline=3)
        self.assertEqual(client._opener.open.call_count, 3)

    def test_snapshot_keeps_accounts_separate_and_independent_timestamps(self):
        reader = Mock()
        reader.account_id = SnapTradePersonalReader("test-client", SIGNING_KEY).account_id
        same_account = {"institution_id": INSTITUTION, "institution_account_id": "internal-only"}
        reader.accounts.return_value = [
            account(ACCOUNT, "Main", sync_status={"positions": "2026-11-20 18:32:00+00:00"}, **same_account),
            account(DUPLICATE, "Brokerage", sync_status={"positions": "2026-11-23T18:00:00Z",
                                                         "balances": "2026-11-22T18:00:00Z"}, **same_account),
            account(RETIREMENT, "Retirement"),
            {**account(ACCOUNT, "Paper simulator"), "is_paper": True},
            {**account(ACCOUNT, "Bank account"), "kind": "deposit"},
        ]
        unsupported = position(cash_equivalent=True)
        adr = {"instrument": {"id": ACCOUNT, "kind": "adr", "symbol": "TSM", "exchange": "XNYS"},
               "units": "-1.25", "currency": "USD", "cost_basis": None}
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
        self.assertEqual(main["positions"][1]["quantity"], "-1.25")
        self.assertIsNone(main["positions"][1]["average_cost"])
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

    def test_dedicated_credential_variable_names_and_values(self):
        settings = BrokerageSettings("BROKER_CLIENT", "BROKER_KEY")
        self.assertIsNone(settings.owner_brokerage({}, other_credentials=()))
        self.assertIsNone(settings.owner_brokerage({"BROKER_CLIENT": "abc", "BROKER_KEY": "model-secret"},
                                                     other_credentials=("model-secret",)))
        self.assertIsInstance(settings.owner_brokerage({"BROKER_CLIENT": "abc", "BROKER_KEY": "broker-secret"},
                                                        other_credentials=()), OwnerBrokerage)
        with self.assertRaises(RuntimeConfigurationError):
            BrokerageSettings("BROKER_CLIENT", "OWNER_RESEARCH_TOKEN")
