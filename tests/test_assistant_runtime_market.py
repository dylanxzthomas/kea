"""Optional market credentials remain independent of the assistant allowance."""
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from backend import assistant_runtime as runtime
from tests.test_owner_api import request


class MarketRuntimeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for item in ("research.sqlite3", "costs.sqlite3"):
            (self.root / item).touch(mode=0o600)
        self.path = self.root / "runtime.json"
        self.value = {
            "schema": runtime.SCHEMA, "research_db": "research.sqlite3", "cost_db": "costs.sqlite3",
            "job_db": "jobs.sqlite3", "sec_cache_dir": "sec-cache",
            "budget": {"period_start": "2026-11-18T00:00:00Z", "period_end": "2026-11-23T00:00:00Z",
                       "cap_usd": "20", "authorized_remaining_usd": "20"},
            "sec": {"user_agent": "Authored Fixture Contact fixture@invalid.invalid",
                    "source_basis": "Offline fixture source basis for private owner tests."},
            "questions": None, "plans": [], "credentials": {"api_key_env": "AUTHORED_OPENAI_KEY"},
            "market_data": {"provider": "alpaca_iex", "key_id_env": "AUTHORED_MARKET_ID",
                            "secret_key_env": "AUTHORED_MARKET_SECRET"},
        }

    def write(self):
        self.path.write_text(json.dumps(self.value))

    def test_dry_run_leaves_credentials_unread_and_provider_offline(self):
        class PrivateEnvironment:
            def get(self, *_):
                raise AssertionError("Market dry-run read the environment")

        self.write()
        with patch.object(runtime.AlpacaIEXClient, "get", side_effect=AssertionError("Market network access")):
            self.assertEqual(runtime.main(["--config", str(self.path)], out=io.StringIO(),
                                          environment=PrivateEnvironment()), 0)
        self.assertFalse((self.root / "jobs.sqlite3").exists())

    def test_credentials_are_opt_in_and_cannot_reuse_openai_or_owner_keys(self):
        self.write()
        config = runtime.load_runtime_config(self.path)
        market_env = {"AUTHORED_MARKET_ID": "authored-alpaca-id", "AUTHORED_MARKET_SECRET": "authored-alpaca-secret"}
        owner_token = "f" * 64
        with patch.object(runtime, "verify_runtime_state"):
            configured = runtime.build_runtime(config, api_key="authored-model-key", token=owner_token,
                                               market_environment=market_env)
            self.assertIsNotNone(configured.service.owner.market_data)
            reused_token = runtime.build_runtime(config, api_key="authored-model-key", token=owner_token,
                                                  market_environment={**market_env, "AUTHORED_MARKET_SECRET": owner_token})
            self.assertIsNone(reused_token.service.owner.market_data)
            unconfigured = runtime.build_runtime(config, api_key="authored-model-key", token=owner_token,
                                                  market_environment={})
            self.assertEqual(request(unconfigured.service.owner, "/owner/v1/market/GOOG?range=1D")[1]["status"],
                             "not_configured")

        self.value["market_data"]["secret_key_env"] = "AUTHORED_OPENAI_KEY"
        self.write()
        with self.assertRaises(runtime.RuntimeConfigurationError):
            runtime.load_runtime_config(self.path)

    def test_commercial_brokerage_runtime_requires_one_registered_user(self):
        configuration = {"provider": "snaptrade_commercial", "client_id_env": "BROKER_ID", "consumer_key_env": "BROKER_KEY",
                         "user_id_env": "BROKER_USER", "user_secret_env": "BROKER_USER_SECRET"}
        self.value["brokerage"] = configuration
        self.write()
        settings = runtime.load_runtime_config(self.path).brokerage_settings
        credentials = {"BROKER_ID": "client", "BROKER_KEY": "key", "BROKER_USER": "kea-owner",
                       "BROKER_USER_SECRET": "owner-secret"}
        with patch.object(runtime, "SnapTradeCommercialReader") as reader:
            self.assertIsNotNone(settings.owner_brokerage(credentials, other_credentials=("model-key",)))
            reader.assert_called_once_with("client", "key", "kea-owner", "owner-secret")
        self.assertIsNone(settings.owner_brokerage({**credentials, "BROKER_USER_SECRET": ""}, other_credentials=()))
        self.assertIsNone(settings.owner_brokerage(credentials, other_credentials=("owner-secret",)))
        for invalid in ({**configuration, "user_secret_env": None}, {**configuration, "user_id_env": "BROKER_KEY"},
                        {name: value for name, value in configuration.items() if name != "user_secret_env"}):
            self.value["brokerage"] = invalid
            self.write()
            with self.assertRaises(runtime.RuntimeConfigurationError):
                runtime.load_runtime_config(self.path)

    def test_brokerage_runtime_credentials_are_separate_and_read_on_request(self):
        self.value["brokerage"] = {"provider": "snaptrade_personal", "client_id_env": "AUTHORED_BROKER_ID",
                                   "consumer_key_env": "AUTHORED_BROKER_KEY"}
        self.write()
        config = runtime.load_runtime_config(self.path)
        environment = {"AUTHORED_BROKER_ID": "authored-client", "AUTHORED_BROKER_KEY": "authored-broker-key",
                       "AUTHORED_MARKET_SECRET": "authored-market-secret"}
        with patch.object(runtime, "verify_runtime_state"), patch.object(runtime.SnapTradePersonalReader, "accounts", return_value=[]) as read:
            def owner(values):
                return runtime.build_runtime(config, api_key="authored-model-key", token="f" * 64,
                                             market_environment=values).service.owner

            configured = owner(environment)
            read.assert_not_called()
            self.assertEqual(request(configured, "/owner/v1/brokerage")[1]["status"], "available")
            read.assert_called_once()
            missing = owner({})
            self.assertEqual(request(missing, "/owner/v1/brokerage")[1]["status"], "not_configured")
            reused = owner({**environment, "AUTHORED_BROKER_KEY": "authored-market-secret"})
            self.assertEqual(request(reused, "/owner/v1/brokerage")[1]["status"], "not_configured")
            read.assert_called_once()

        self.value["brokerage"]["consumer_key_env"] = "AUTHORED_MARKET_SECRET"
        self.write()
        with self.assertRaises(runtime.RuntimeConfigurationError):
            runtime.load_runtime_config(self.path)
