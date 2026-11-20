"""Authored origin/framing checks over memory HTTP; no listener, TLS or credentials."""
from dataclasses import FrozenInstanceError
from email.message import Message
import io
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from backend.http_limits import PrivateHTTPSOriginPolicy, local_request_allowed
from backend import owner_api, research_api


ORIGIN = "https://owner.example"
TOKEN = "c" * 64  # Fictional owner token, never a real credential.


def headers(*pairs):
    result = Message()
    for name, value in pairs:
        result[name] = value
    return result


class BodyInput(io.BytesIO):
    def __init__(self, value):
        super().__init__(value)
        self.body_reads = []

    def read(self, size=-1):
        self.body_reads.append(size)
        return super().read(size)


class Connection:
    def __init__(self, method, target, values, body):
        self.input = BodyInput((f"{method} {target} HTTP/1.1\r\n" + "\r\n".join(values) + "\r\n\r\n").encode("latin-1") + body)
        self.output = bytearray()

    def makefile(self, *args):
        return self.input

    def sendall(self, data):
        self.output.extend(data)

    def settimeout(self, seconds):
        pass


class PrivateOriginTests(unittest.TestCase):
    def policy(self):
        return PrivateHTTPSOriginPolicy((ORIGIN, "https://mac.local:8443", "https://192.168.1.7"))

    def test_canonical_configuration_is_bounded_immutable_and_exact(self):
        policy = self.policy()
        with self.assertRaises(FrozenInstanceError):
            policy.origins = ("https://other.example",)
        for origins in [(), (ORIGIN,) * 2, (ORIGIN,) * 9, [ORIGIN], ORIGIN, None]:
            with self.subTest(origins=origins), self.assertRaises(ValueError):
                PrivateHTTPSOriginPolicy(origins)
        invalid = ["http://owner.example", "HTTPS://owner.example", "https://Owner.example", "https://owner.example/",
                   "https://owner.example:443", "https://owner.example:0443", "https://owner.example:0", "https://owner.example:65536",
                   "https://owner.example:", "https://owner.example/path", "https://owner.example?", "https://owner.example#",
                   "https://user:secret@owner.example", "https://*.example", "https://owner.example.", "https://a..example",
                   "https://-owner.example", "https://owner_.example", "https://caf\u00e9.example", "https://%6fwner.example",
                   "https://[::1]", "https://[2001:db8::1]", "https://127.1", "https://2130706433", "https://0177.0.0.1",
                   "https://0x7f000001", "https://127.0x0.0.1", "https://999.1.1.1", "https://1.2.3", "https://owner.example\\evil",
                   " https://owner.example", "https://owner.example\n", "https://" + "a" * 64 + ".example"]
        for origin in invalid:
            with self.subTest(origin=origin), self.assertRaises(ValueError):
                PrivateHTTPSOriginPolicy((origin,))

    def test_host_origin_and_port_binding_no_wildcards_or_forwarded_authority(self):
        policy = self.policy()
        for origin in policy.origins:
            self.assertTrue(policy.allows(headers(("Host", origin[8:])), server_port=8788))
            self.assertTrue(policy.allows(headers(("Host", origin[8:]), ("Origin", origin)), server_port=8788))
        bad = [[], [("Host", "owner.example:443")], [("Host", "OWNER.example")], [("Host", "owner.example.")],
               [("Host", "owner.example.attacker.invalid")], [("Host", "localhost:8788")],
               [("Host", "owner.example"), ("Host", "owner.example")],
               [("Host", "owner.example"), ("Origin", ORIGIN), ("Origin", ORIGIN)],
               [("Host", "owner.example"), ("Origin", "null")], [("Host", "owner.example"), ("Origin", ORIGIN + "/")],
               [("Host", "owner.example"), ("Origin", "http://owner.example")],
               [("Host", "owner.example"), ("Origin", "https://mac.local:8443")],
               [("Host", "owner.example"), ("Sec-Fetch-Site", "cross-site")],
               [("Host", "attacker.invalid"), ("X-Forwarded-Host", "owner.example"), ("X-Forwarded-Proto", "https")]]
        for values in bad:
            with self.subTest(values=values):
                self.assertFalse(policy.allows(headers(*values), server_port=8788))
        self.assertTrue(policy.allows(headers(("Host", "owner.example"), ("X-Forwarded-Proto", "http"),
                                              ("X-Forwarded-For", "attacker-controlled"))))
        # Accepting these headers is deliberately not a claim about the TLS front end.
        self.assertFalse(local_request_allowed(headers(("Host", "owner.example")), server_port=8788))

    def request(self, *, method="GET", target="/owner/v1/companies", extra=(), host="owner.example", body=b"", authenticated=True,
                policy=True, maximum=0, assistant=False, peer="127.0.0.1", limiter=None):
        service = Mock()
        service.companies.return_value = {"schema_version": "owner-companies-v1", "companies": []}
        base = owner_api.make_handler(service, token=TOKEN, request_policy=self.policy() if policy else None,
                                      maximum_request_body_bytes=maximum, limiter=limiter)
        if assistant:
            class Handler(base):
                def do_POST(self):
                    size = int(self.headers.get("Content-Length", "0"))
                    self.send_json(200, {"read": len(self.rfile.read(size))})
        else:
            Handler = base
        values = ["Host: " + host, "Connection: close"]
        if authenticated:
            values.append("Authorization: Bearer " + TOKEN)
        values.extend(extra)
        connection = Connection(method, target, values, body)
        Handler(connection, (peer, 12), SimpleNamespace(server_port=8788))
        return bytes(connection.output), connection.input.body_reads, service

    def test_policy_selected_by_server_and_authentication_unchanged(self):
        response, reads, service = self.request()
        self.assertIn(b"200 OK", response)
        self.assertEqual(reads, [])
        service.companies.assert_called_once()
        response, reads, service = self.request(authenticated=False)
        self.assertIn(b"401 Unauthorized", response)
        self.assertEqual(reads, [])
        service.companies.assert_not_called()
        response, _, _ = self.request(policy=False, extra=("X-Forwarded-Host: owner.example", "X-Forwarded-Proto: https"))
        self.assertIn(b"403 Forbidden", response)
        response, _, _ = self.request(policy=False, host="localhost:8788")
        self.assertIn(b"200 OK", response)

    def test_forwarded_client_identity_never_changes_limiter_peer(self):
        limiter = Mock()
        limiter.check.return_value = SimpleNamespace(allowed=True)
        self.request(extra=("X-Forwarded-For: 203.0.113.4",), peer="127.0.0.7", limiter=limiter)
        limiter.check.assert_called_once_with("127.0.0.7")

    def test_injected_capability_and_body_bounds_reject_invalid_configuration(self):
        for value in [True, False, -1, 4097, "1", 1.0, None]:
            for create in [research_api.make_handler, lambda service, **kwargs: owner_api.make_handler(service, token=TOKEN, **kwargs)]:
                with self.subTest(value=value), self.assertRaises(ValueError):
                    create(Mock(), maximum_request_body_bytes=value)
        for value in [lambda *_: True, {}, (), ORIGIN, True]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                research_api.make_handler(Mock(), request_policy=value)
        with patch.object(owner_api, "BoundedHTTPServer") as server:
            owner_api.make_server(("127.0.0.1", 8788), Mock(), token=TOKEN, request_policy=self.policy(), maximum_request_body_bytes=4096)
            self.assertEqual(server.call_args.args[0], ("127.0.0.1", 8788))
        with self.assertRaises(ValueError):
            owner_api.make_server(("0.0.0.0", 8788), Mock(), token=TOKEN, request_policy=self.policy())

    def test_default_body_policy_and_owner_post_remain_closed(self):
        for target in ["/assistant/v1/questions", "/assistant/v1/research", "/owner/v1/companies"]:
            response, reads, _ = self.request(method="POST", target=target, extra=("Content-Length: 2",), body=b"{}")
            self.assertIn(b"400 Bad Request", response)
            self.assertEqual(reads, [])
        response, reads, _ = self.request(method="POST", target="/assistant/v1/questions", extra=("Content-Length: 2",),
                                          body=b"{}", maximum=4096)
        self.assertIn(b"405 Method Not Allowed", response)
        self.assertEqual(reads, [])

    def test_bounded_positive_post_only_for_exact_two_assistant_paths(self):
        for target in ["/assistant/v1/questions", "/assistant/v1/research"]:
            for size in [1, 4096]:
                response, reads, _ = self.request(method="POST", target=target, extra=(f"Content-Length: {size}",),
                                                  body=b"x" * size, maximum=4096, assistant=True)
                self.assertIn(b"200 OK", response)
                self.assertEqual(reads, [size])
        for method, target in [("GET", "/assistant/v1/questions"), ("PUT", "/assistant/v1/questions"),
                               ("POST", "/assistant/v1/questions?x=1"), ("POST", "/assistant/v1/questions#part"),
                               ("POST", "/assistant/v1/questions/"), ("POST", "/assistant/v1/%71uestions"),
                               ("POST", "//assistant/v1/questions"), ("POST", "///assistant/v1/research"),
                               ("POST", "https://owner.example/assistant/v1/questions"), ("POST", "/owner/v1/draft")]:
            response, reads, _ = self.request(method=method, target=target, extra=("Content-Length: 2",), body=b"{}", maximum=4096, assistant=True)
            self.assertIn(b"400 Bad Request", response)
            self.assertEqual(reads, [])
        response, reads, _ = self.request(method="POST", target="/assistant/v1/questions", extra=("Content-Length: 2",), body=b"{}", maximum=1, assistant=True)
        self.assertIn(b"400 Bad Request", response)
        self.assertEqual(reads, [])

    def test_framing_expectation_and_auth_refused_before_body_read(self):
        for extra in [("Content-Length: 4097",), ("Content-Length: -1",), ("Content-Length: 1.0",), ("Content-Length: ²",),
                      ("Content-Length: 2", "Content-Length: 2"), ("Content-Length: 2", "Transfer-Encoding: identity"),
                      ("Content-Length: 00000000002",)]:
            response, reads, _ = self.request(method="POST", target="/assistant/v1/questions", extra=extra, body=b"{}", maximum=4096, assistant=True)
            self.assertIn(b"400 Bad Request", response)
            self.assertEqual(reads, [])
        response, reads, _ = self.request(method="POST", target="/assistant/v1/questions", extra=("Content-Length: 2", "Expect: 100-continue"),
                                          body=b"{}", maximum=4096, assistant=True)
        self.assertIn(b"417 Expectation Failed", response)
        self.assertNotIn(b"100 Continue", response)
        self.assertEqual(reads, [])
        response, reads, _ = self.request(method="POST", target="/assistant/v1/questions", extra=("Content-Length: 2",), body=b"{}",
                                          maximum=4096, assistant=True, authenticated=False)
        self.assertIn(b"401 Unauthorized", response)
        self.assertEqual(reads, [])


if __name__ == "__main__":
    unittest.main()
