"""Keep the generation schema aligned with the existing uncertainty contract."""
from copy import deepcopy
import re
import unittest

from backend import model_provider as m, research as r
from tests.test_indexed_selection import indexed
from tests.test_model_provider import packet


class InterpretationSchemaTests(unittest.TestCase):
    def test_label_alone_does_not_satisfy_prose_uncertainty_and_cited_numbers_still_work(self):
        source = packet()
        pattern = re.compile(m._schema(source)["properties"]["interpretations"]["items"]["properties"]["text"]["pattern"])
        unqualified = "The reported revenue does not establish profitability."
        qualified = "The reported $12 million may provide a starting point, but does not establish profitability."
        self.assertIsNone(pattern.search(unqualified))
        self.assertIsNotNone(pattern.search(qualified))
        response = indexed(source)
        response["interpretations"] = [{"text": unqualified,
            "citations": deepcopy(response["facts"][0]["citations"]),
            "qualifier": "Possible interpretation, not a forecast."}]
        with self.assertRaisesRegex(r.ResearchValidationError, "explicit uncertainty"):
            r.validate_draft(r.resolve_indexed_draft(response, source), source)
        response["interpretations"][0]["text"] = qualified
        accepted = r.validate_draft(r.resolve_indexed_draft(response, source), source)
        self.assertIn("$12", accepted.facts[0].text)
        self.assertEqual(accepted.interpretations[0].text, qualified)


if __name__ == "__main__":
    unittest.main()
