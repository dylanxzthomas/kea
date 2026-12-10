"""Explicit optional private assistant capability beside unchanged owner reads.

One process owns the worker lock. Job admission is durable, inference is one
bounded attempt, and all responses require the existing private bearer session.
Importing this module never reads keys, starts work or exposes a listener.

The handler extends `owner_api`'s read-only handler with the POST routes
(evidence questions, research jobs, brokerage connect, listing watch), the
analyst desk and chat routes, and, when configured, Supabase member sign-in with
per-member daily limits (see `accounts`). `assistant_runtime` wires it up.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal
import fcntl
import hashlib
import hmac
import json
import logging
from pathlib import Path
import re
import threading
import time
from urllib.parse import parse_qs, urlsplit

from .evidence_questions import EvidenceQuestion, MODEL_SCHEMA, run_question, validate_question, validate_answer_result
from .http_limits import BoundedHTTPServer
from .owner_api import make_handler as owner_handler
from .owner_brokerage import BROKERAGE_CONNECT_ROUTE, PRIORITY_BROKERS, valid_history_account
from .owner_listing_watch import LISTING_WATCH_BATCH_ROUTE, LISTING_WATCH_ROUTE, ListingWatchFull
from .analyst import routes as analyst_routes
from . import accounts as user_accounts
from .owner_listings import ListingNotFound
from .owner_jobs import JobStore, JobCapacity, JobConflict, filing_watch_request_id, filing_watch_retry_request_id
from .research import ExecutionLimits, _instant
from .research_api import COMPANY_BY_SYMBOL, utc_now

MAX_BODY_BYTES = 4096
_UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z", re.ASCII)
_VERSION = re.compile(r"research:[0-9a-f]{64}\Z", re.ASCII)


class AssistantError(ValueError):
    """Invalid or refused assistant request; the handler maps it to a 400 without detail."""
    pass


class AdmissionClosed(AssistantError):
    """A valid new request arrived after shutdown admission closed."""


@dataclass(frozen=True)
class QuestionDependencies:
    """Model provider and budget ledger opened for one question attempt."""
    provider: object
    budget: object


@dataclass(frozen=True)
class QuestionPolicy:
    """Authorized spending window for evidence questions.

    Validated on construction: the period must be non-empty, the cap must be a finite
    Decimal in (0, 20] USD, and one attempt's `limits.maximum_cost_usd` may not exceed
    the cap or $0.20.
    """
    cost_db_path: Path
    period_start: str
    period_end: str
    cap_usd: Decimal
    limits: ExecutionLimits
    open_ended: bool = False

    def __post_init__(self):
        if (_instant(self.period_start) >= _instant(self.period_end)
                or type(self.open_ended) is not bool
                or not isinstance(self.cap_usd, Decimal) or not self.cap_usd.is_finite()
                or not Decimal(0) < self.cap_usd <= Decimal(20)
                or not isinstance(self.limits, ExecutionLimits)
                or self.limits.maximum_cost_usd > min(self.cap_usd, Decimal("0.20"))):
            raise AssistantError("A bounded authorized question policy is required.")
        object.__setattr__(self, "cost_db_path", Path(self.cost_db_path).resolve())

    def check_budget(self, budget):
        """Raise AssistantError unless `budget` is the canonical ledger for this policy.

        Compares the ledger's SQLite file path, period, cap and open-ended flag; any
        mismatch or read error refuses the question.
        """
        try:
            files = budget.connection.execute("PRAGMA database_list").fetchall()
            main = next(row[2] for row in files if row[1] == "main")
            state = budget.snapshot()
            if (Path(main).resolve() != self.cost_db_path
                    or state["period_start"] != self.period_start or state["period_end"] != self.period_end
                    or state["cap_usd"] != self.cap_usd or budget.open_ended != self.open_ended):
                raise ValueError()
        except Exception:
            raise AssistantError("Question budget does not match the canonical authorized ledger.") from None


def _identity(value, regex):
    if not isinstance(value, str) or not regex.fullmatch(value):
        raise AssistantError("A canonical assistant request identity is required.")
    return value


def _request(body, fields):
    if type(body) is not dict or set(body) != set(fields):
        raise AssistantError("The assistant request shape is invalid.")
    _identity(body["request_id"], _UUID)
    if not isinstance(body["symbol"], str) or body["symbol"] not in COMPANY_BY_SYMBOL:
        raise AssistantError("A supported company is required.")


class PrivateAssistantService:
    """Durable job admission plus one background worker for questions and research drafts.

    Owns the worker lock file beside the job store (one worker per store), runs the
    filing watch and listing watch on 60-second clocks between jobs, and stops
    admitting new requests outside `admission_period` (unless `open_ended`) or after
    `stop_admission`. Existing jobs and receipts stay readable either way.
    """
    def __init__(self, owner, jobs, *, question_dependencies=None, question_policy=None,
                 generation=None, now=utc_now, admission_period=None, open_ended=False, filing_watch=None,
                 listing_watch=None):
        if not isinstance(jobs, JobStore):
            raise AssistantError("An explicit separate durable job store is required.")
        if (question_dependencies is None) != (question_policy is None):
            raise AssistantError("Question execution requires explicit dependencies and policy together.")
        if question_dependencies is not None and (not callable(question_dependencies) or not isinstance(question_policy, QuestionPolicy)):
            raise AssistantError("Question execution is not configured safely.")
        self.owner, self.jobs = owner, jobs
        self.question_dependencies, self.question_policy = question_dependencies, question_policy
        self.generation, self.now = generation, now
        self.filing_watch = filing_watch
        self.listing_watch = listing_watch
        self._filing_watch_failed = False
        period = admission_period
        if period is None and question_policy is not None:
            period = (question_policy.period_start, question_policy.period_end)
        if (type(open_ended) is not bool or (open_ended and period is None)
                or (question_policy is not None and question_policy.open_ended != open_ended)):
            raise AssistantError("A matching explicit admission expiry policy is required.")
        if period is not None:
            if (type(period) is not tuple or len(period) != 2 or _instant(period[0]) >= _instant(period[1])
                    or (question_policy is not None and period != (question_policy.period_start, question_policy.period_end))):
                raise AssistantError("A matching bounded admission period is required.")
        self.admission_period = period
        self.open_ended = open_ended
        self._admission_lock = threading.RLock()
        self._closing = False
        self._wake, self._stop = threading.Event(), threading.Event()
        self._thread, self._lock_file = None, None

    def admission_active(self):
        """Return True if new requests may be admitted now.

        False after `stop_admission`, before the period starts, after it ends (unless
        open-ended), or if the clock cannot be read.
        """
        with self._admission_lock:
            if self._closing:
                return False
            if self.admission_period is None:
                return True
            try:
                now = _instant(self.now())
                return (_instant(self.admission_period[0]) <= now
                        and (self.open_ended or now < _instant(self.admission_period[1])))
            except Exception:
                return False

    def stop_admission(self):
        """Linearize closure after prior enqueues, before any later new request.

        Existing jobs are untouched. A closed instance never reopens; an explicit
        restart constructs a fresh service over the same durable stores.
        """
        with self._admission_lock:
            self._closing = True

    def capabilities(self):
        """Return which assistant features are enabled right now (`assistant-capabilities-v1`)."""
        active = self.admission_active()
        return {"schema_version": "assistant-capabilities-v1", "questions_enabled": self.question_dependencies is not None and active,
                "research_enabled": self.generation is not None and active, "maximum_question_characters": 500,
                "maximum_active_jobs": 1}

    def submit_question(self, body):
        """Validate and durably enqueue an evidence question about one draft version.

        Idempotent on `request_id`: a repeat returns the existing job even after admission
        closes. The fingerprint ties the job to the exact symbol, version and question
        text. Raises AdmissionClosed after shutdown and AssistantError when disabled.
        """
        _request(body, {"request_id", "symbol", "version_id", "question"})
        _identity(body["version_id"], _VERSION)
        validate_question(body["question"])
        if self.question_dependencies is None:
            raise AssistantError("Questions are not enabled for this private service.")
        # Same exact question+version identity as EvidenceQuestion.fingerprint,
        # independent of an inspection timestamp or mutable current-version row.
        fingerprint = hashlib.sha256(json.dumps([MODEL_SCHEMA, body["symbol"], body["version_id"], body["question"]],
                                    ensure_ascii=False, separators=(",", ":")).encode()).hexdigest()
        with self._admission_lock:
            if not self.admission_active() and self.jobs.get_request(body["request_id"]) is None:
                if self._closing:
                    raise AdmissionClosed("New assistant admission is closed.")
                raise AssistantError("The authorized research window has ended. Existing research remains readable.")
            job = self.jobs.submit(request_id=body["request_id"], kind="question", symbol=body["symbol"],
                                   version_id=body["version_id"], payload={"question": body["question"]}, fingerprint=fingerprint)
            self._wake.set()
            return job

    def submit_research(self, body, *, watch_filing=None):
        """Validate and enqueue a research-draft job for one filing.

        Request ids reserved for the filing watch are refused unless `watch_filing` (the
        watch's own proof) is passed. Same idempotency and admission rules as questions.
        """
        _request(body, {"request_id", "symbol", "filing_id", "previous_version_id"})
        event_id = body["filing_id"]
        if isinstance(event_id, str) and (body["request_id"] == filing_watch_retry_request_id(event_id)
                or (watch_filing is None and body["request_id"] == filing_watch_request_id(event_id))):
            raise AssistantError("This research identity belongs to the filing watch.")
        if body["previous_version_id"] is not None:
            _identity(body["previous_version_id"], _VERSION)
        if self.generation is None:
            raise AssistantError("Research execution is not enabled for this private service.")
        with self._admission_lock:
            if not self.admission_active() and self.jobs.get_request(body["request_id"]) is None:
                if self._closing:
                    raise AdmissionClosed("New assistant admission is closed.")
                raise AssistantError("The authorized research window has ended. Existing research remains readable.")
            source = {} if watch_filing is None else {"watch_filing": watch_filing}
            job = self.generation.submit(request_id=body["request_id"], symbol=body["symbol"],
                                         filing_id=body["filing_id"], previous_version_id=body["previous_version_id"], **source)
            self._wake.set()
            return job

    def submit_watch_retry(self, *, parent, symbol, filing_id, form, published_at, source_url):
        """Internal watch admission. Owner HTTP requests cannot supply this proof."""
        with self._admission_lock:
            if self.generation is None or not self.admission_active():
                raise AdmissionClosed("New assistant admission is closed.")
            job = self.generation.submit_watch_retry(parent=parent, symbol=symbol, filing_id=filing_id,
                                                     form=form, published_at=published_at, source_url=source_url)
            self._wake.set()
            return job

    def _question(self, job):
        version = self.owner.reader.get_version(COMPANY_BY_SYMBOL[job.symbol]["cik"], job.version_id)
        payload = job.payload
        if type(payload) is not dict or set(payload) != {"question"}:
            raise AssistantError("Stored question request is invalid.")
        question = EvidenceQuestion(job.symbol, version, payload["question"])
        if question.fingerprint != job.fingerprint:
            raise AssistantError("Stored question fingerprint changed.")
        return question

    def receipt(self, job_id):
        """Return the public receipt for a job, or None if unknown.

        For succeeded jobs the stored result is revalidated first (question answers
        against their evidence; research results against the referenced draft); a
        mismatch raises instead of returning a stale or altered result.
        """
        job = self.jobs.get(job_id)
        if job is None:
            return None
        if job.state == "succeeded":
            if job.kind == "question":
                question = self._question(job)
                validate_answer_result(job.result, question, now=self.now)
            else:
                result = job.result
                fields = {"schema_version", "version_id", "event_id", "previous_version_id", "change_kind", "source_checked_at"}
                if (type(result) is not dict or set(result) != fields or result["schema_version"] != "assistant-research-result-v1"
                        or result["previous_version_id"] != job.version_id
                        or result["event_id"] != job.payload.get("filing_id")
                        or result["change_kind"] not in {"initial_research", "new_filing", "changed_source_snapshot", "same_source_new_draft", "unchanged"}
                        or _instant(result["source_checked_at"]) > _instant(self.now())):
                    raise AssistantError("Stored research result is invalid.")
                draft = self.owner.draft(job.symbol, _identity(result["version_id"], _VERSION))
                if draft["event_id"] != result["event_id"]:
                    raise AssistantError("Stored research event identity differs.")
        return job.receipt()

    def run_one(self):
        """The single owning worker claims before touching sources or providers."""
        job = self.jobs.claim()
        if job is None:
            return None
        try:
            if job.kind == "research":
                if self.generation is None:
                    return self.jobs.finish(job.job_id, state="blocked", error_code="provider_unavailable")
                return self.generation.execute(job)
            if self.question_dependencies is None:
                return self.jobs.finish(job.job_id, state="blocked", error_code="provider_unavailable")
            try:
                question = self._question(job)
                question.check_access(self.now())
            except Exception:
                return self.jobs.finish(job.job_id, state="blocked", error_code="evidence_unavailable")
            with self.question_dependencies() as dependencies:
                if not isinstance(dependencies, QuestionDependencies):
                    raise AssistantError("Explicit question dependencies are required.")
                self.question_policy.check_budget(dependencies.budget)
                outcome = run_question(question, provider=dependencies.provider, budget=dependencies.budget,
                                       limits=self.question_policy.limits, call_id="assistant-question:" + job.job_id, now=self.now)
            return self.jobs.finish(job.job_id, state=outcome.state, result=outcome.result, error_code=outcome.error_code)
        except Exception:
            # No raw exception/provider detail crosses this boundary. If an
            # operation may have started, no new attempt is admitted for this ID.
            return self.jobs.finish(job.job_id, state="failed", error_code="generation_failed" if job.kind == "research" else "provider_failed")

    def start(self):
        """Start the single background worker; refused once the service is closing."""
        with self._admission_lock:
            if self._closing:
                raise AssistantError("This service is closing. Explicit restart requires a fresh service instance.")
            self._start_worker()

    def _start_worker(self):
        if self._thread is not None:
            raise AssistantError("The assistant worker is already started.")
        path = self.jobs.path.with_name(self.jobs.path.name + ".worker.lock")
        lock_file = path.open("a+b")
        path.chmod(0o600)
        try:
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.jobs.recover_interrupted()
        except Exception:
            lock_file.close()
            raise AssistantError("Another assistant worker owns these jobs, or startup recovery failed.") from None
        self._lock_file = lock_file
        self._stop.clear()
        def work():
            next_watch_tick = 0
            next_listing_tick = 0
            try:
                while not self._stop.is_set():
                    if self.filing_watch is not None and time.monotonic() >= next_watch_tick:
                        try:
                            self.filing_watch.tick(self)
                            self._filing_watch_failed = False
                        except Exception:
                            # Watch state/SEC trouble should not stop Ask, Create,
                            # or existing reads. A job remains durable if admitted.
                            self._filing_watch_failed = True
                        next_watch_tick = time.monotonic() + 60
                    if self._stop.is_set():
                        break
                    try:
                        job = self.run_one()
                    except Exception:
                        # A store failure leaves durable state for explicit
                        # restart recovery; never spin/retry the provider call.
                        self._stop.set()
                        break
                    if (self.listing_watch is not None and not self._stop.is_set()
                            and time.monotonic() >= next_listing_tick):
                        try:
                            self.listing_watch.tick()
                        except Exception:
                            logging.getLogger(__name__).warning("The listed-stock filing watch could not refresh.")
                        next_listing_tick = time.monotonic() + 60
                    if job is not None:
                        # Recheck both monitor clocks between bounded jobs even when the queue stays busy.
                        continue
                    self._wake.wait(1)
                    self._wake.clear()
            finally:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
                lock_file.close()
        self._thread = threading.Thread(target=work, daemon=True, name="private-assistant-worker")
        self._thread.start()

    def close(self):
        """Stop admission and the worker, waiting up to 35 s for an in-flight attempt.

        Raises AssistantError if the worker is still running after the wait, leaving the
        lock held so no second worker can start on the same jobs.
        """
        self.stop_admission()
        self._stop.set(); self._wake.set()
        if self._thread is not None:
            self._thread.join(timeout=35)
            if self._thread.is_alive():
                raise AssistantError("The active bounded attempt is still ending; worker ownership was retained.")
            self._thread = None


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise AssistantError("Duplicate request fields are not accepted.")
        result[key] = value
    return result


def make_handler(service, *, token, limiter=None, request_policy=None):
    """Build the private assistant HTTP handler on top of the owner handler.

    Adds POST bodies (at most MAX_BODY_BYTES, JSON only, duplicate keys refused) for
    questions, research jobs, brokerage connect, the listing watch and analyst
    routes, plus GET for the filing/listing watches, assistant job receipts and
    analyst reads. When the service carries `kea_users`, Supabase JWTs are also
    accepted, but only for `accounts.user_route_allowed` routes and subject to the
    member's daily usage limits; the owner token keeps every route without limits.
    """
    # Body admission remains opt-in and only for these exact assistant POST
    # paths. The inherited parse authenticates before this handler reads bytes.
    listing_paths = {LISTING_WATCH_ROUTE, LISTING_WATCH_BATCH_ROUTE}
    post_paths = {BROKERAGE_CONNECT_ROUTE} if service.listing_watch is None else {BROKERAGE_CONNECT_ROUTE, *listing_paths}
    analyst_desk, analyst_chat = getattr(service, "analyst_desk", None), getattr(service, "analyst_chat", None)
    analyst_paths = set(analyst_routes.POST_ROUTES) if analyst_desk is not None else set()
    post_paths = {*post_paths, *analyst_paths}
    Base = owner_handler(service.owner, token=token, limiter=limiter,
                         request_policy=request_policy, maximum_request_body_bytes=MAX_BODY_BYTES,
                         extra_post_paths=post_paths)
    # Signed-in Kea users (Supabase): only when the server is configured for them.
    users, usage = getattr(service, "kea_users", None), getattr(service, "kea_usage", None)
    Reader = Base.__mro__[1]

    class Handler(Base):
        kea_user = None
        kea_profile = None
        _last_status = None

        def parse_request(self):
            self.kea_user, self.kea_profile, self._last_status = None, None, None
            if users is None:
                return super().parse_request()
            # The reader's checks (rate limit, origin, framing) run first, as for the owner.
            if not Reader.parse_request(self):
                return False
            values = self.headers.get_all("Authorization", [])
            candidate = values[0][7:] if len(values) == 1 and values[0].startswith("Bearer ") else ""
            if self.headers.get_all("Cookie", []):
                self.send_json(401, {"error": "Private owner authentication is required."})
                return False
            if candidate and len(candidate) == len(token) and hmac.compare_digest(candidate, token):
                return True  # the owner: every route, no daily limits
            if user_accounts.looks_like_jwt(candidate):
                user = users.verify(candidate)
                if user is not None:
                    if user_accounts.user_route_allowed(self.command, self.path):
                        self.kea_user = user
                        return True
                    # A signed-in member asking for an owner-only route: "not available", not "signed out",
                    # so the app hides that feature instead of dropping the member's connection.
                    self.send_json(404, {"error": "This isn't available on your Kea account."})
                    return False
            self.send_json(401, {"error": "Sign in to Kea to continue."})
            return False

        def send_json(self, status, payload, *, retry_after=None):
            self._last_status = status
            super().send_json(status, payload, retry_after=retry_after)

        def do_GET(self):
            if analyst_routes.handles_get(self.path):
                analyst_routes.handle_get(self, analyst_desk)
                return
            if self.path == LISTING_WATCH_ROUTE:
                if service.listing_watch is None:
                    self.send_json(404, {"error": "Listing monitoring is not enabled."})
                    return
                try:
                    snapshot = service.listing_watch.snapshot()
                except Exception:
                    self.send_json(503, {"error": "The listed-stock watch could not be read."})
                    return
                self.send_listing_filings(snapshot)
                return
            if self.path == "/owner/v1/filing-watch":
                if service.filing_watch is None:
                    self.send_json(404, {"error": "Filing monitoring is not enabled."})
                    return
                try:
                    snapshot = service.filing_watch.snapshot(service)
                    if service._filing_watch_failed:
                        snapshot["status"] = "check_failed"
                except Exception:
                    self.send_json(503, {"error": "The automatic filing watch is temporarily unavailable."})
                    return
                self.send_json(200, snapshot)
                return
            if not self.path.startswith("/assistant/"):
                return super().do_GET()
            try:
                if len(self.path) > 512:
                    raise AssistantError("Request URL exceeds the bound.")
                target = urlsplit(self.path)
                if target.scheme or target.netloc or target.fragment:
                    raise AssistantError("Invalid request target.")
                if target.path == "/assistant/v1/capabilities" and not target.query:
                    self.send_json(200, service.capabilities())
                    return
                if target.path != "/assistant/v1/jobs":
                    self.send_json(404, {"error": "Endpoint not found."})
                    return
                query = parse_qs(target.query, strict_parsing=True, keep_blank_values=True, max_num_fields=1)
                if set(query) != {"job_id"} or len(query["job_id"]) != 1:
                    raise AssistantError("Invalid job query.")
                identifier = _identity(query["job_id"][0], _UUID)
            except (ValueError, TypeError):
                self.send_json(400, {"error": "The assistant request is invalid."})
                return
            try:
                receipt = service.receipt(identifier)
                if receipt is None:
                    self.send_json(404, {"error": "This private assistant job is unavailable."})
                else:
                    self.send_json(200, receipt)
            except Exception:
                self.send_json(404, {"error": "This private assistant result or its evidence is unavailable. Open the original sources."})

        def do_POST(self):
            if self.path not in {"/assistant/v1/questions", "/assistant/v1/research", BROKERAGE_CONNECT_ROUTE, *listing_paths, *analyst_paths}:
                self.send_json(404, {"error": "Endpoint not found."})
                return
            if self.path in listing_paths and service.listing_watch is None:
                self.send_json(404, {"error": "Listing monitoring is not enabled."})
                return
            lengths = self.headers.get_all("Content-Length", [])
            types = self.headers.get_all("Content-Type", [])
            if len(lengths) != 1 or not lengths[0].isascii() or not lengths[0].isdigit() or not 1 <= int(lengths[0]) <= MAX_BODY_BYTES:
                self.send_json(400, {"error": "A bounded JSON request body is required."})
                return
            if len(types) != 1 or types[0].lower() not in {"application/json", "application/json; charset=utf-8"}:
                self.send_json(415, {"error": "Use an application/json request."})
                return
            try:
                raw = self.rfile.read(int(lengths[0]))
                if len(raw) != int(lengths[0]):
                    raise AssistantError("Incomplete request body.")
                body = json.loads(raw.decode("utf-8"), object_pairs_hook=_pairs,
                                  parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
                if self.path == BROKERAGE_CONNECT_ROUTE:
                    if body == {}:
                        portal = service.owner.brokerage_connection_portal()
                    elif isinstance(body, dict) and set(body) == {"broker"} and isinstance(body["broker"], str) and body["broker"] in PRIORITY_BROKERS:
                        portal = service.owner.brokerage_connection_portal(body["broker"])
                    elif isinstance(body, dict) and set(body) == {"account"} and valid_history_account(body["account"]):
                        portal = service.owner.brokerage_connection_portal(account=body["account"])
                    else:
                        raise AssistantError("Choose a supported read-only brokerage option.")
                    self.send_json(200, portal)
                    return
                if self.path in analyst_paths:
                    kind = user_accounts.USAGE_KIND.get(self.path) if self.kea_user is not None else None
                    if kind is not None and usage is not None:
                        if kind == "chat":
                            if not usage.take(self.kea_user.id, kind):
                                self.send_json(429, {"error": user_accounts.USAGE_MESSAGE[kind]})
                                return
                        elif usage.remaining(self.kea_user.id).get(kind, 1) <= 0:
                            self.send_json(429, {"error": user_accounts.USAGE_MESSAGE[kind]})
                            return
                    if self.kea_user is not None and self.path == analyst_routes.CHAT_ROUTE:
                        self.kea_profile = users.profile(self.kea_user)
                    analyst_routes.handle_post(self, self.path, body, analyst_desk, analyst_chat)
                    # A new analysis or news scan counts only when it actually started.
                    if kind in ("analysis", "news") and usage is not None and self._last_status == 202:
                        usage.take(self.kea_user.id, kind)
                    return
                if self.path == LISTING_WATCH_ROUTE:
                    self.send_listing_filings(service.listing_watch.set_followed(body))
                    return
                if self.path == LISTING_WATCH_BATCH_ROUTE:
                    self.send_listing_filings(service.listing_watch.follow_batch(body))
                    return
                job = service.submit_question(body) if self.path.endswith("/questions") else service.submit_research(body)
                # A duplicate pending request remains 202; completed existing
                # work is returned200, never submitted a second time.
                self.send_json(200 if job.state in {"succeeded", "failed", "blocked"} else 202, service.receipt(job.job_id))
            except ListingWatchFull:
                self.send_json(409, {"error": "Remove a followed listed stock before adding another one."})
            except ListingNotFound:
                self.send_json(404, {"error": "The SEC no longer confirms this listing."})
            except AdmissionClosed:
                self.send_json(503, {"error": "New private assistant requests are temporarily unavailable. Keep this request identity; existing research remains readable."})
            except JobConflict:
                self.send_json(409, {"error": "This request identity already belongs to different work. No new attempt was made."})
            except JobCapacity:
                self.send_json(503, {"error": "The assistant queue is full. Keep this request identity and check later."}, retry_after=2)
            except (ValueError, TypeError, KeyError, UnicodeError, RecursionError):
                self.send_json(400, {"error": "The assistant request is invalid or this capability is unavailable."})
            except Exception:
                self.send_json(503, {"error": "The assistant request could not be verified. Keep its identity; no automatic retry was made."})
    return Handler


def make_server(server_address, service, *, token, limiter=None, request_policy=None):
    """Bind the assistant handler in a BoundedHTTPServer at `server_address`."""
    return BoundedHTTPServer(server_address, make_handler(service, token=token, limiter=limiter, request_policy=request_policy))
