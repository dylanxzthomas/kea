"""Process-local admission limits for the loopback-only pilot HTTP readers.

Design: docs/design/backend-services.md
"""
from collections import OrderedDict
from dataclasses import dataclass
from http.server import ThreadingHTTPServer
import ipaddress
import math
import re
import threading
import time
from urllib.parse import urlsplit


def local_request_allowed(headers, *, server_port=None):
    """Restrict browser access to this actual loopback authority, not a proxy.

    A loopback bind alone does not validate an attacker-controlled Host after
    DNS rebinding. Native clients normally omit Origin and remain supported.
    This is request-origin restriction, not authentication of a local process.
    """
    hosts, origins = headers.get_all("Host", []), headers.get_all("Origin", [])
    if len(hosts) != 1 or len(origins) > 1:
        return False
    def authority(value):
        if not isinstance(value, str) or len(value) > 100 or value.endswith(":") or any(c.isspace() for c in value) or any(c in value for c in "\\/@?#,"):
            raise ValueError()
        parsed = urlsplit("http://" + value)
        if parsed.hostname not in {"localhost", "127.0.0.1"} or parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment:
            raise ValueError()
        port = parsed.port if parsed.port is not None else 80
        if not 1 <= port <= 65535:
            raise ValueError()
        return parsed.hostname, port
    try:
        host = authority(hosts[0])
        if server_port is not None and host[1] != server_port:
            return False
        if origins:
            origin = urlsplit(origins[0])
            if origin.scheme != "http" or origin.path or origin.query or origin.fragment or authority(origin.netloc) != host:
                return False
        if any(value.strip().lower() == "cross-site" for value in headers.get_all("Sec-Fetch-Site", [])):
            return False
        return True
    except ValueError:
        return False


def _canonical_https_origin(value):
    """One exact ASCII HTTPS origin; no URL normalization or inferred proxy trust.

    DNS and canonical dotted IPv4 are supported. IPv6, shorthand/octal/hex IPs,
    encoded hosts, a trailing slash/dot, and an explicit default port are refused.
    """
    if not isinstance(value, str) or not value.isascii() or len(value) > 272:
        raise ValueError("Configure a bounded canonical HTTPS origin.")
    found = re.fullmatch(r"https://([a-z0-9.-]+)(?::([1-9][0-9]{0,4}))?", value, re.ASCII)
    if found is None:
        raise ValueError("Configure a canonical HTTPS origin without credentials, path or query.")
    host, port = found.groups()
    if len(host) > 253 or any(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label, re.ASCII) is None for label in host.split(".")):
        raise ValueError("Configure an exact lowercase ASCII hostname or dotted IPv4 address.")
    if re.fullmatch(r"[0-9.]+", host, re.ASCII):
        try:
            if str(ipaddress.IPv4Address(host)) != host:
                raise ValueError()
        except ValueError:
            raise ValueError("Shorthand or noncanonical IP addresses are not supported.") from None
    elif all(re.fullmatch(r"(?:0x[0-9a-f]+|[0-9]+)", label, re.ASCII) for label in host.split(".")):
        raise ValueError("Hexadecimal or mixed numeric IP addresses are not supported.")
    if port is not None and (int(port) > 65535 or int(port) == 443):
        raise ValueError("Use a canonical nondefault HTTPS port, or omit port 443.")
    return value


@dataclass(frozen=True)
class PrivateHTTPSOriginPolicy:
    """Explicit authority policy for a trusted TLS front end on a loopback listener.

    This checks Host/Origin only. It does not prove TLS, authenticate a proxy, or
    replace owner bearer authentication. The operator must separately enforce
    TLS/reachability at the front end and preserve its configured external Host.
    Forwarded headers never select this policy or establish caller identity.
    """
    origins: tuple[str, ...]

    def __post_init__(self):
        if type(self.origins) is not tuple or not 1 <= len(self.origins) <= 8:
            raise ValueError("Configure one through eight immutable HTTPS origins.")
        for origin in self.origins:
            _canonical_https_origin(origin)
        if len(set(self.origins)) != len(self.origins):
            raise ValueError("Configured HTTPS origins must be distinct.")

    def allows(self, headers, *, server_port=None):
        """True when the request's single Host (and Origin, if sent) matches a configured origin.

        Requests marked Sec-Fetch-Site: cross-site are refused.
        """
        # server_port is the loopback hop, not the public/private TLS authority.
        hosts, origins = headers.get_all("Host", []), headers.get_all("Origin", [])
        if len(hosts) != 1 or len(origins) > 1 or not isinstance(hosts[0], str):
            return False
        matched = next((origin for origin in self.origins if origin[8:] == hosts[0]), None)
        if matched is None or (origins and origins[0] != matched):
            return False
        return not any(value.strip().lower() == "cross-site" for value in headers.get_all("Sec-Fetch-Site", []))


@dataclass(frozen=True)
class RateLimits:
    """Token-bucket settings for RequestLimiter.

    Defaults: 12-request burst refilling at 1/s per peer, 48 burst at 8/s
    globally, at most 256 tracked peers, idle peers forgotten after 300 s.
    """
    peer_burst: int = 12
    peer_per_second: float = 1.0
    global_burst: int = 48
    global_per_second: float = 8.0
    maximum_peers: int = 256
    idle_seconds: float = 300.0

    def __post_init__(self):
        for value, maximum in ((self.peer_burst, 1_000), (self.global_burst, 1_000), (self.maximum_peers, 10_000)):
            if type(value) is not int or not 1 <= value <= maximum:
                raise ValueError("Invalid bounded HTTP rate-limit capacity.")
        for value in (self.peer_per_second, self.global_per_second, self.idle_seconds):
            if type(value) not in (int, float) or not math.isfinite(value) or value <= 0:
                raise ValueError("HTTP rate limits need positive finite intervals/rates.")
        if self.peer_per_second > 1_000 or self.global_per_second > 1_000 or not self.peer_burst/self.peer_per_second <= self.idle_seconds <= 86_400:
            raise ValueError("Idle expiry must not refill a peer earlier than its token recovery.")


@dataclass(frozen=True)
class Admission:
    """Result of a rate-limit check; `retry_after` is whole seconds when refused."""
    allowed: bool
    retry_after: int = 0


class RequestLimiter:
    """Thread-safe token buckets; unknown peers are refused when the table is full.

    No X-Forwarded-For, cookie, header or user-supplied identity is accepted.
    Active buckets are not evicted to make room for rotating peer addresses.
    """
    def __init__(self, limits=RateLimits(), *, clock=time.monotonic):
        self.limits, self.clock = limits, clock
        self._lock = threading.Lock()
        self._peers = OrderedDict()
        self._global_tokens = float(limits.global_burst)
        self._updated = None

    @property
    def tracked_peer_count(self):
        with self._lock:
            return len(self._peers)

    def check(self, actual_peer_ip):
        """Charge one request to the global and per-peer buckets and return an Admission.

        The peer is the socket address only (IPv4-mapped IPv6 normalized). Denied
        per-peer attempts still consume global capacity. A non-finite clock
        reading refuses the request.
        """
        try:
            if not isinstance(actual_peer_ip, str) or len(actual_peer_ip) > 64:
                raise ValueError()
            address = ipaddress.ip_address(actual_peer_ip)
            peer = str(address.ipv4_mapped or address) if isinstance(address, ipaddress.IPv6Address) else str(address)
        except ValueError:
            peer = "invalid-peer"  # one bounded fallback bucket, never a hostname lookup
        with self._lock:
            now = self.clock()
            if type(now) not in (int, float) or not math.isfinite(now):
                return Admission(False, 1)
            if self._updated is None:
                self._updated = now
            now = max(now, self._updated)  # a regressing injected clock never refunds tokens
            self._global_tokens = min(self.limits.global_burst,
                self._global_tokens + (now-self._updated)*self.limits.global_per_second)
            self._updated = now
            while self._peers and now-next(iter(self._peers.values()))[2] >= self.limits.idle_seconds:
                self._peers.popitem(last=False)
            if self._global_tokens < 1:
                return Admission(False, max(1, math.ceil((1-self._global_tokens)/self.limits.global_per_second)))
            self._global_tokens -= 1  # denied per-peer attempts also consume global capacity
            bucket = self._peers.get(peer)
            if bucket is None:
                if len(self._peers) >= self.limits.maximum_peers:
                    until_expiry = self.limits.idle_seconds-(now-next(iter(self._peers.values()))[2])
                    return Admission(False, max(1, math.ceil(until_expiry)))
                bucket = [float(self.limits.peer_burst), now, now]
                self._peers[peer] = bucket
            bucket[0] = min(self.limits.peer_burst, bucket[0] + (now-bucket[1])*self.limits.peer_per_second)
            bucket[1] = bucket[2] = now
            self._peers.move_to_end(peer)
            if bucket[0] < 1:
                return Admission(False, max(1, math.ceil((1-bucket[0])/self.limits.peer_per_second)))
            bucket[0] -= 1
            return Admission(True)


class BoundedHTTPServer(ThreadingHTTPServer):
    """No application pending queue: at capacity, send a bounded 503 and close.

    The OS listen backlog is also bounded. This is not an internet-facing WAF
    or distributed limiter; both CLI readers deliberately remain loopback-only.
    """
    daemon_threads = True
    block_on_close = False

    def __init__(self, server_address, handler, *, maximum_workers=8, pending_connections=16, bind_and_activate=True):
        if server_address[0] not in {"127.0.0.1", "localhost"}:
            raise ValueError("The local pilot reader binds only to loopback.")
        for value, maximum in ((maximum_workers, 32), (pending_connections, 64)):
            if type(value) is not int or not 1 <= value <= maximum:
                raise ValueError("Invalid bounded HTTP worker/backlog capacity.")
        self.request_queue_size = pending_connections
        self._slots = threading.BoundedSemaphore(maximum_workers)
        self._active_lock, self._active = threading.Lock(), 0
        super().__init__(server_address, handler, bind_and_activate=bind_and_activate)

    @property
    def active_requests(self):
        with self._active_lock:
            return self._active

    def process_request(self, request, client_address):
        """Hand the connection to a worker thread, or reply 503 with Retry-After: 1 when all workers are busy."""
        if not self._slots.acquire(blocking=False):
            body = b'{"error":"The local research reader is busy; retry later."}'
            reply = (b"HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json; charset=utf-8\r\n"
                     b"Connection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
                     b"Retry-After: 1\r\nContent-Length: " + str(len(body)).encode() + b"\r\n\r\n" + body)
            try:
                request.settimeout(0.1)
                request.sendall(reply)
            except OSError:
                pass
            finally:
                self.shutdown_request(request)
            return
        with self._active_lock:
            self._active += 1
        try:
            super().process_request(request, client_address)
        except Exception:
            self._release_slot()
            self.shutdown_request(request)
            raise

    def _release_slot(self):
        with self._active_lock:
            self._active -= 1
        self._slots.release()

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._release_slot()
