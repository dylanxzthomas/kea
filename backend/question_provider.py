"""Explicit Responses adapter for exact-version private evidence questions.

Design: docs/design/backend-services.md
"""
from dataclasses import dataclass
from decimal import localcontext, ROUND_CEILING
import json
import time

from .evidence_questions import MODEL_SCHEMA, INSTRUCTIONS, answer_schema
from .model_provider import (OpenAIResearchProvider, ModelProviderError, HTTPResponse,
                             ENDPOINT, MAX_RESPONSE_BYTES, _post, _decode)
from .research import ProviderFailure, _safe_provider_failure


@dataclass(frozen=True)
class OpenAIEvidenceQuestionProvider(OpenAIResearchProvider):
    """OpenAI Responses adapter for evidence questions, reusing the research provider's key, model and rates."""
    def prepare(self, question, limits):
        """Build the request body for one question, or raise preflight_refused.

        Refuses when the input exceeds the character limit or a worst-case cost
        exceeds `limits.maximum_cost_usd`.
        """
        text = json.dumps(question.model_data(), ensure_ascii=False, allow_nan=False, separators=(",", ":"))
        if len(text) + len(INSTRUCTIONS) > limits.maximum_input_characters:
            failure = ProviderFailure("preflight_refused")
            raise ModelProviderError(failure.message, failure=failure)
        request = {"model": self.model, "instructions": INSTRUCTIONS, "input": text,
                   "text": {"format": {"type": "json_schema", "name": "evidence_answer", "strict": True,
                                        "schema": answer_schema(question)}},
                   "max_output_tokens": limits.maximum_output_tokens, "store": False, "stream": False,
                   "background": False, "tools": [], "tool_choice": "none", "truncation": "disabled", "service_tier": "default"}
        if self.reasoning_effort is not None:
            request["reasoning"] = {"effort": self.reasoning_effort}
        body = json.dumps(request, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode()
        token_bound = len(body) + 8192
        rates = (self.rates.input_per_million, self.rates.cached_input_per_million,
                 self.rates.cache_write_30m_per_million, self.rates.cache_write_12h_per_million)
        with localcontext() as context:
            context.prec = 100
            context.rounding = ROUND_CEILING
            bound = (token_bound * max(r for r in rates if r is not None)
                     + limits.maximum_output_tokens * self.rates.output_per_million) / 1_000_000
        if token_bound > self.rates.maximum_input_tokens or bound > limits.maximum_cost_usd:
            failure = ProviderFailure("preflight_refused")
            raise ModelProviderError(failure.message, failure=failure)
        return body

    def answer(self, question, limits):
        """Make one Responses call and return the raw answer with measured usage.

        No retries. A refused or malformed answer comes back empty with usage kept
        so the caller can still settle the cost.
        """
        body = self.prepare(question, limits)
        try:
            started = time.monotonic()
            response = (self.transport or _post)(body, self.api_key, limits.deadline_seconds, MAX_RESPONSE_BYTES)
            if time.monotonic() - started >= limits.deadline_seconds:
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
        if (not isinstance(response, HTTPResponse) or response.status != 200 or response.final_url != ENDPOINT
                or not isinstance(response.body, bytes) or len(response.body) > MAX_RESPONSE_BYTES):
            if isinstance(response, HTTPResponse) and response.status != 200:
                failure = ProviderFailure.from_http(response.status)
            else:
                failure = ProviderFailure("response_invalid")
            raise ModelProviderError(failure.message, failure=failure)
        data = _decode(response.body)
        if type(data) is not dict:
            raise ModelProviderError("Provider response is not an object.")
        usage = self.rates.usage(data, self.model)
        answer = {}
        if data.get("status") == "completed" and data.get("error") is None and data.get("incomplete_details") is None:
            output = data.get("output")
            if isinstance(output, list) and all(type(item) is dict and item.get("type") in {"message", "reasoning"} for item in output):
                messages = [item for item in output if item.get("type") == "message"]
                if len(messages) == 1 and messages[0].get("role") == "assistant" and messages[0].get("status") == "completed":
                    content = messages[0].get("content")
                    if isinstance(content, list) and len(content) == 1 and type(content[0]) is dict and content[0].get("type") == "output_text":
                        text = content[0].get("text")
                        if isinstance(text, str) and len(text) <= limits.maximum_output_characters:
                            try:
                                parsed = _decode(text)
                                if type(parsed) is dict and parsed.get("schema") == MODEL_SCHEMA:
                                    answer = parsed
                            except ModelProviderError:
                                pass
        # Malformed/refused/incomplete content still carries measured usage;
        # the core settles that usage before rejecting the answer.
        return {"answer": answer, "usage": usage}
