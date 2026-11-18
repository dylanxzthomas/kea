"""Rejected upstream responses must release their streams; never contacts a host."""
import io
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError

from backend import documents, model_provider, research_api


class HTTPResourceCleanupTests(unittest.TestCase):
    def rejected(self, url):
        stream = io.BytesIO(b'confidential-fixture-body')
        return HTTPError(url, 403, 'Forbidden', {}, stream), stream

    def test_document_fetch_closes_rejected_stream(self):
        url = 'https://www.sec.gov/Archives/edgar/data/1045810/000104581026999999/fixture.htm'
        rejected, stream = self.rejected(url)
        client = documents.DocumentClient(user_agent='OFFLINE', fetcher=Mock(side_effect=rejected))
        with patch.object(documents, 'validate_user_agent', return_value='OFFLINE TEST ONLY'):
            with self.assertRaises(documents.DocumentError) as caught:
                client.fetch(url, published_at='2026-11-17')
        self.assertTrue(stream.closed)
        self.assertNotIn('confidential', str(caught.exception))

    def test_metadata_fetch_closes_rejected_stream(self):
        url = 'https://data.sec.gov/submissions/CIK0001045810.json'
        rejected, stream = self.rejected(url)
        opener = Mock()
        opener.open.side_effect = rejected
        with patch.object(research_api.request, 'build_opener', return_value=opener):
            with self.assertRaises(research_api.ResearchError):
                research_api.SECClient(user_agent='OFFLINE TEST ONLY')._network_fetch(url)
        self.assertTrue(stream.closed)
        self.assertEqual(opener.open.call_count, 1)

    def test_model_transport_closes_rejected_stream_without_leaking_body(self):
        rejected, stream = self.rejected(model_provider.ENDPOINT)
        opener = Mock()
        opener.open.side_effect = rejected
        with patch.object(model_provider.request, 'build_opener', return_value=opener):
            with self.assertRaises(model_provider.ModelProviderError) as caught:
                model_provider._post(b'{}', 'fixture-not-a-key', 1, 100)
        self.assertTrue(stream.closed)
        self.assertEqual(opener.open.call_count, 1)
        self.assertNotIn('confidential', str(caught.exception))
        self.assertNotIn('fixture-not-a-key', str(caught.exception))
