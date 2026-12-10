"""Explicit, server-only OpenAI Responses adapter. Importing never sends a request.

Design: docs/design/backend-services.md
"""
from dataclasses import dataclass, field
from decimal import Decimal, localcontext, ROUND_CEILING
import json
import re
import time
from urllib import error, request

from .research import ExecutionLimits, ProviderFailure, ProviderIdentity, ResearchPacket, INDEXED_SCHEMA_VERSION, _safe_provider_failure
from .source_segments import catalog_for, MAX_RESOLVED_QUOTE_CHARACTERS

ENDPOINT = "https://api.openai.com/v1/responses"
MAX_RESPONSE_BYTES = 128_000
REASONING_EFFORTS = frozenset({"none", "low", "medium"})


class ModelProviderError(ValueError):
    """Sanitized failure; never includes keys, provider messages or source text."""

    def __init__(self, message, *, failure=None):
        self.failure = failure if type(failure) is ProviderFailure else ProviderFailure("provider_error")
        super().__init__(message)


def _integer(value):
    if type(value) is not int or not 0 <= value <= 1_000_000:
        raise ModelProviderError("Unverified token usage.")
    return value


def _object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ModelProviderError("Ambiguous JSON response.")
        result[key] = value
    return result


def _decode(body):
    try:
        return json.loads(body, object_pairs_hook=_object,
                          parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
    except (ValueError, UnicodeError, RecursionError):
        raise ModelProviderError("Unreadable provider JSON.") from None


@dataclass(frozen=True)
class RateCard:
    """Operator-verified USD per million tokens for one bounded standard tier."""
    model: str
    input_per_million: Decimal
    cached_input_per_million: Decimal
    output_per_million: Decimal
    maximum_input_tokens: int
    cache_write_30m_per_million: Decimal | None = None
    cache_write_12h_per_million: Decimal | None = None

    def __post_init__(self):
        for rate in (self.input_per_million, self.cached_input_per_million, self.output_per_million,
                     self.cache_write_30m_per_million, self.cache_write_12h_per_million):
            if rate is not None and (not isinstance(rate, Decimal) or not rate.is_finite() or not 0 <= rate <= 100_000):
                raise ModelProviderError("Rates require finite nonnegative Decimal values.")
        if self.input_per_million is None or self.cached_input_per_million is None or self.output_per_million is None:
            raise ModelProviderError("Explicit input, cached-input and output rates are required.")
        if type(self.maximum_input_tokens) is not int or not 1 <= self.maximum_input_tokens <= 1_000_000:
            raise ModelProviderError("An explicit flat-rate input-token ceiling is required.")

    def usage(self, response, model):
        """Check a Responses API usage block and price it with this card.

        Raises ModelProviderError on an unconfirmed model or service tier, unknown
        token dimensions, totals that do not reconcile, or cache writes without a
        configured rate. Returns provider, model, token counts and cost_usd.
        """
        if response.get("model") != model or model != self.model or response.get("service_tier") != "default":
            raise ModelProviderError("Provider model or pricing tier was not confirmed.")
        usage = response.get("usage")
        if not isinstance(usage, dict) or set(usage) - {"input_tokens", "input_tokens_details", "output_tokens", "output_tokens_details", "total_tokens"}:
            raise ModelProviderError("Unknown or missing usage dimensions.")
        total_in, total_out = _integer(usage.get("input_tokens")), _integer(usage.get("output_tokens"))
        details, out_details = usage.get("input_tokens_details"), usage.get("output_tokens_details", {})
        if not isinstance(details, dict) or set(details) - {"cached_tokens", "cache_write_tokens", "cache_write_tokens_details"} or not isinstance(out_details, dict) or set(out_details) - {"reasoning_tokens"}:
            raise ModelProviderError("Unsupported token accounting dimensions.")
        cached, written = _integer(details.get("cached_tokens")), _integer(details.get("cache_write_tokens", 0))
        if cached + written > total_in or total_in > self.maximum_input_tokens or _integer(out_details.get("reasoning_tokens", 0)) > total_out:
            raise ModelProviderError("Usage exceeds configured pricing coverage.")
        if "total_tokens" in usage and _integer(usage["total_tokens"]) != total_in + total_out:
            raise ModelProviderError("Token totals do not reconcile.")
        write = details.get("cache_write_tokens_details") or {}
        if not isinstance(write, dict) or set(write) - {"ttl_30m_tokens", "ttl_12h_tokens"}:
            raise ModelProviderError("Unsupported cache-write pricing dimension.")
        short, long = _integer(write.get("ttl_30m_tokens", 0)), _integer(write.get("ttl_12h_tokens", 0))
        if short + long != written or (short and self.cache_write_30m_per_million is None) or (long and self.cache_write_12h_per_million is None):
            raise ModelProviderError("Cache writes lack verified retention-specific rates.")
        with localcontext() as context:
            context.prec = 34
            cost = ((total_in-cached-written)*self.input_per_million + cached*self.cached_input_per_million
                    + total_out*self.output_per_million + short*(self.cache_write_30m_per_million or Decimal(0))
                    + long*(self.cache_write_12h_per_million or Decimal(0))) / 1_000_000
        return {"provider": "openai", "model": model, "input_tokens": total_in,
                "output_tokens": total_out, "cost_usd": str(cost)}


@dataclass(frozen=True)
class HTTPResponse:
    """Raw provider HTTP result returned by a transport."""
    status: int
    body: bytes = field(repr=False)
    final_url: str = ENDPOINT


class _NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _post(body, api_key, timeout, maximum_bytes):
    req = request.Request(ENDPOINT, data=body, method="POST", headers={"Authorization": "Bearer " + api_key,
                          "Content-Type": "application/json", "Accept": "application/json", "Accept-Encoding": "identity"})
    try:
        started = time.monotonic()
        # Ignore environment proxy settings; the endpoint/host is not caller input.
        with request.build_opener(request.ProxyHandler({}), _NoRedirect()).open(req, timeout=timeout) as response:
            if response.geturl() != ENDPOINT or response.status != 200 or response.headers.get("Content-Encoding", "identity") != "identity":
                failure = ProviderFailure.from_http(response.status) if response.status != 200 else ProviderFailure("response_invalid")
                raise ModelProviderError(failure.message, failure=failure)
            content = bytearray()
            while len(content) <= maximum_bytes:
                if time.monotonic()-started >= timeout:
                    failure = ProviderFailure("timeout")
                    raise ModelProviderError(failure.message, failure=failure)
                chunk = response.read1(min(8_192, maximum_bytes + 1-len(content)))
                if time.monotonic()-started >= timeout:
                    failure = ProviderFailure("timeout")
                    raise ModelProviderError(failure.message, failure=failure)
                if not chunk:
                    break
                content.extend(chunk)
            return HTTPResponse(response.status, bytes(content), response.geturl())
    except error.HTTPError as exc:
        failure = ProviderFailure.from_http(exc.code)
        try:
            exc.close()
        except Exception:
            pass
        raise ModelProviderError(failure.message, failure=failure) from None
    except ModelProviderError as exc:
        failure = _safe_provider_failure(exc)
        raise ModelProviderError(failure.message, failure=failure) from None
    except TimeoutError:
        failure = ProviderFailure("timeout")
        raise ModelProviderError(failure.message, failure=failure) from None
    except error.URLError as exc:
        failure = ProviderFailure("timeout" if isinstance(exc.reason, TimeoutError) else "transport_error")
        raise ModelProviderError(failure.message, failure=failure) from None
    except Exception:
        failure = ProviderFailure("transport_error")
        raise ModelProviderError(failure.message, failure=failure) from None


def _schema(packet):
    string = lambda maximum: {"type": "string", "maxLength": maximum}
    obj = lambda props: {"type": "object", "properties": props, "required": list(props), "additionalProperties": False}
    array = lambda item, maximum: {"type": "array", "items": item, "maxItems": maximum}
    # Keep each evidence ID paired with its own source version rather than
    # permitting the cross product of independent enums. The core still checks
    # every resolved substring against that exact source after generation.
    cite = {"anyOf": [obj({"evidence_id": {"type": "string", "enum": [e.id]},
                           "source_version": {"type": "string", "enum": [e.source_version]},
                           "start_segment": ({"type": "integer", "enum": [1]} if len(e.excerpt) <= MAX_RESOLVED_QUOTE_CHARACTERS
                                             else {"type": "integer", "minimum": 1, "maximum": len(catalog_for(e).segments)}),
                           "end_segment": ({"type": "integer", "enum": [len(catalog_for(e).segments)]} if len(e.excerpt) <= MAX_RESOLVED_QUOTE_CHARACTERS
                                           else {"type": "integer", "minimum": 1, "maximum": len(catalog_for(e).segments)})}) for e in packet.evidence]}
    citations = {**array(cite, 8), "minItems": 1}
    fact = obj({"citations": {**citations, "maxItems": 1}})
    fact_limit = min(3, len(packet.evidence))
    interpretation = obj({"text": {**string(2_000), "pattern": "^[^0-9]* may [^0-9]*$"}, "citations": citations,
                          "qualifier": {"type": "string", "enum": ["Possible interpretation, not a forecast."]}})
    return obj({"schema": {"type": "string", "enum": [INDEXED_SCHEMA_VERSION]},
                "packet_hash": {"type": "string", "enum": [packet.fingerprint]},
                "title": {**string(160), "pattern": "^[^0-9]*$"},
                "summary_fact_index": {"type": "integer", "minimum": 0, "maximum": fact_limit-1},
                "facts": {**array(fact, fact_limit), "minItems": 1}, "interpretations": array(interpretation, 1), "questions": array(string(500), 1)})


def _has_complete_short_citations(candidate, packet):
    """Enforce this request's short-context rule, never rewrite saved drafts.

    The core still owns structure, exact resolution and historical replay. A
    malformed new response keeps measured usage and becomes a rejected draft.
    """
    sources = {e.id: (e.source_version, len(catalog_for(e).segments)
                     if len(e.excerpt) <= MAX_RESOLVED_QUOTE_CHARACTERS else None)
               for e in packet.evidence}
    for field in ("facts", "interpretations"):
        claims = candidate.get(field)
        if not isinstance(claims, list):
            return False
        for claim in claims:
            if not isinstance(claim, dict) or not isinstance(claim.get("citations"), list):
                return False
            for citation in claim["citations"]:
                if not isinstance(citation, dict) or not isinstance(citation.get("evidence_id"), str):
                    return False
                source = sources.get(citation["evidence_id"])
                if source is None or citation.get("source_version") != source[0]:
                    return False
                if source[1] is not None and (type(citation.get("start_segment")) is not int
                                            or type(citation.get("end_segment")) is not int
                                            or citation["start_segment"] != 1 or citation["end_segment"] != source[1]):
                    return False
    return True


def _has_focused_shape(candidate, packet):
    """Request-only limits; confirmed malformed output is never truncated."""
    facts, interpretations, questions = (candidate.get(name) for name in ("facts", "interpretations", "questions"))
    if (not isinstance(facts, list) or not 1 <= len(facts) <= min(3, len(packet.evidence))
            or not isinstance(interpretations, list) or len(interpretations) > 1
            or not isinstance(questions, list) or len(questions) > 1):
        return False
    primary_sources = set()
    for fact in facts:
        if (not isinstance(fact, dict) or not isinstance(fact.get("citations"), list)
                or len(fact["citations"]) != 1 or not isinstance(fact["citations"][0], dict)):
            return False
        source = fact["citations"][0].get("evidence_id")
        if not isinstance(source, str) or source in primary_sources:
            return False
        primary_sources.add(source)
    return all(isinstance(point, dict) and isinstance(point.get("text"), str)
               and re.fullmatch(r"[^0-9]* may [^0-9]*", point["text"]) is not None
               for point in interpretations)


@dataclass(frozen=True)
class OpenAIResearchProvider:
    """Single-call OpenAI Responses adapter that drafts research from a ResearchPacket.

    The API key is supplied explicitly (never read from the environment).
    A test transport may be injected; it marks the provider identity as a test.
    """
    api_key: str = field(repr=False)
    model: str
    rates: RateCard
    transport: object = field(default=None, repr=False)
    reasoning_effort: str | None = None
    identity: ProviderIdentity = field(init=False)

    def __post_init__(self):
        if not isinstance(self.api_key, str) or not 1 <= len(self.api_key) <= 500 or any(not 33 <= ord(c) <= 126 for c in self.api_key):
            raise ModelProviderError("An explicit server-side API key is required.")
        if not isinstance(self.model, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,99}", self.model) or not isinstance(self.rates, RateCard) or self.rates.model != self.model:
            raise ModelProviderError("Explicit matching model and rate card are required.")
        if self.transport is not None and not callable(self.transport):
            raise ModelProviderError("Injected transport must be callable.")
        if self.reasoning_effort is not None and (not isinstance(self.reasoning_effort, str) or self.reasoning_effort not in REASONING_EFFORTS):
            raise ModelProviderError("Reasoning effort must be none, low or medium when explicitly configured.")
        object.__setattr__(self, "identity", ProviderIdentity("openai", self.model, is_test=self.transport is not None))

    def synthesize(self, packet: ResearchPacket, limits: ExecutionLimits) -> dict:
        """Make one strict-JSON-schema Responses call and return {'draft', 'usage'}.

        Before sending, refuses (preflight_refused) if the input exceeds the
        character limit or a conservative worst-case cost exceeds
        `limits.maximum_cost_usd`. No retries, tools or storage. A refused,
        incomplete or malformed answer returns an empty draft with measured usage
        so the caller still settles the cost.
        """
        payload = packet.model_payload()
        source_data = {key: value for key, value in payload.items() if key != "system_instructions"}
        text = json.dumps(source_data, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
        if len(text) + len(payload["system_instructions"]) > limits.maximum_input_characters:
            failure = ProviderFailure("preflight_refused")
            raise ModelProviderError(failure.message, failure=failure)
        request_body = {"model": self.model, "instructions": payload["system_instructions"], "input": text,
                           "text": {"format": {"type": "json_schema", "name": "research_draft", "strict": True, "schema": _schema(packet)}},
                           "max_output_tokens": limits.maximum_output_tokens, "store": False, "stream": False,
                           "background": False, "tools": [], "tool_choice": "none", "truncation": "disabled", "service_tier": "default"}
        if self.reasoning_effort is not None:
            request_body["reasoning"] = {"effort": self.reasoning_effort}
        body = json.dumps(request_body, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode()
        token_bound = len(body) + 8_192  # conservative text/framing allowance; no cached discount assumed
        rate_bound = max(rate for rate in (self.rates.input_per_million, self.rates.cached_input_per_million,
                         self.rates.cache_write_30m_per_million, self.rates.cache_write_12h_per_million) if rate is not None)
        with localcontext() as context:
            context.prec = 100
            context.rounding = ROUND_CEILING
            cost_bound = (token_bound*rate_bound + limits.maximum_output_tokens*self.rates.output_per_million)/1_000_000
        if token_bound > self.rates.maximum_input_tokens or cost_bound > limits.maximum_cost_usd:
            failure = ProviderFailure("preflight_refused")
            raise ModelProviderError(failure.message, failure=failure)
        try:
            started = time.monotonic()
            response = (self.transport or _post)(body, self.api_key, limits.deadline_seconds, MAX_RESPONSE_BYTES)
            if time.monotonic()-started >= limits.deadline_seconds:
                failure = ProviderFailure("timeout")
                raise ModelProviderError(failure.message, failure=failure)
        except ModelProviderError as exc:
            failure = _safe_provider_failure(exc)
            raise ModelProviderError(failure.message, failure=failure) from None
        except TimeoutError:
            failure = ProviderFailure("timeout")
            raise ModelProviderError(failure.message, failure=failure) from None
        except Exception:
            failure = ProviderFailure("transport_error")
            raise ModelProviderError(failure.message, failure=failure) from None
        if not isinstance(response, HTTPResponse) or response.status != 200 or response.final_url != ENDPOINT or not isinstance(response.body, bytes) or len(response.body) > MAX_RESPONSE_BYTES:
            if isinstance(response, HTTPResponse) and response.status != 200:
                failure = ProviderFailure.from_http(response.status)
            elif isinstance(response, HTTPResponse) and isinstance(response.body, bytes) and len(response.body) > MAX_RESPONSE_BYTES:
                failure = ProviderFailure("response_limit")
            else:
                failure = ProviderFailure("response_invalid")
            raise ModelProviderError(failure.message, failure=failure)
        data = _decode(response.body)
        if not isinstance(data, dict):
            raise ModelProviderError("Provider response is not an object.")
        usage = self.rates.usage(data, self.model)  # no fabricated zero-cost failures
        draft = {}
        if data.get("status") == "completed" and data.get("error") is None and data.get("incomplete_details") is None:
            output = data.get("output")
            if isinstance(output, list) and all(isinstance(item, dict) and item.get("type") in {"message", "reasoning"} for item in output):
                messages = [item for item in output if item.get("type") == "message"]
                if len(messages) == 1 and messages[0].get("role") == "assistant" and messages[0].get("status") == "completed":
                    content = messages[0].get("content")
                    if isinstance(content, list) and len(content) == 1 and isinstance(content[0], dict) and content[0].get("type") == "output_text":
                        answer = content[0].get("text")
                        if isinstance(answer, str) and len(answer) <= limits.maximum_output_characters:
                            try:
                                candidate = _decode(answer)
                                # This adapter requested indexed v3, so a provider
                                # cannot downgrade it to an older accepted
                                # callback/replay shape. Keep measured usage.
                                if (isinstance(candidate, dict) and candidate.get("schema") == INDEXED_SCHEMA_VERSION
                                        and _has_focused_shape(candidate, packet)
                                        and _has_complete_short_citations(candidate, packet)):
                                    draft = candidate
                            except ModelProviderError:
                                pass
        # Refusals/incomplete/malformed drafts retain confirmed usage, then the
        # core settles the bill and rejects {}, never publishes an empty report.
        return {"draft": draft, "usage": usage}
