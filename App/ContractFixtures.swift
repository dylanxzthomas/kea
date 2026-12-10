//
//  ContractFixtures.swift
//  Kea
//
//  Debug-only synthetic wire-contract fixtures, embedded as JSON strings for the "Contract state
//  previews" gallery. Generated from contracts/fixtures/*.json by
//  tests/native/embed_contract_fixtures.py; do not edit by hand.
//  Design: docs/design/ios-app.md
//

#if DEBUG
import Foundation

// GENERATED from contracts/fixtures/*.json — do not edit by hand.
// Regenerate: python3 tests/native/embed_contract_fixtures.py. tests/native/native_fixture_check.swift
// fails if these copies drift from the canonical contract fixtures.
// These are SYNTHETIC wire-contract fixtures (fictional accessions, dates and text). They are
// shown only inside the Debug "Contract state previews" gallery, always labeled, never saved,
// cached or mixed into Today.

/// One named fixture. `decode()` parses it as a `ResearchFixtureEnvelope`.
struct ContractFixture: Identifiable {
    let name: String
    let json: String
    var id: String { name }

    func decode() throws -> ResearchFixtureEnvelope {
        try ResearchJSON.decoder.decode(ResearchFixtureEnvelope.self, from: Data(json.utf8))
    }

    static let all: [ContractFixture] = [
        ContractFixture(name: "demo_illustrative.json", json: #"""
{
  "fixture_description": "Synthetic wire-contract test; not actual SEC data. All accessions, dates and source-text claims in this fixture are invented. Never load this wrapper as live app content.",
  "payload": {
    "mode": "demo",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "demo:fictional-margin-scenario-v1:NVDA",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "DEMO \u00b7 NVDA reading-list sample: fictional growth and margins",
        "published_at": "2026-01-01",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "earnings",
        "summary": "Illustrative only. This invented example demonstrates a research card; it is not research or financial information about NVIDIA.",
        "facts": [
          {
            "text": "FICTIONAL scenario: an imaginary company has 12% revenue growth and operating margin falls from 20% to 17%.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [
          {
            "text": "ILLUSTRATIVE interpretation: revenue growth could support a constructive view if its economics prove durable.",
            "evidence_ids": [
              "E1"
            ],
            "type": "interpretation"
          }
        ],
        "bear_case": [
          {
            "text": "ILLUSTRATIVE interpretation: lower operating margin could undermine the value of the reported growth.",
            "evidence_ids": [
              "E1"
            ],
            "type": "interpretation"
          }
        ],
        "watch_next": [
          "Fictional learning prompt: check what caused the margin change.",
          "Switch to Live SEC to request actual filing metadata; no automatic fallback occurs."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "FICTIONAL scenario \u2014 no external source",
            "url": "https://example.invalid/fictional/nvda",
            "published_at": "2026-01-01",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "FICTIONAL SCENARIO: An imaginary company reports revenue growth of 12%, while its operating margin falls from 20% to 17%. This is invented learning material, not a statement about any listed company."
          }
        ],
        "coverage": "illustrative",
        "is_demo": true
      }
    ],
    "warnings": [
      "DEMO: original fictional learning material, not actual company research."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "live_empty_error.json", json: #"""
{
  "fixture_description": "Synthetic wire-contract test; not actual SEC data. All accessions, dates and source-text claims in this fixture are invented. Never load this wrapper as live app content.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [],
    "warnings": [
      "SEC access unavailable. No live items could be retrieved; no sample content was substituted."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "live_metadata.json", json: #"""
{
  "fixture_description": "Synthetic wire-contract test; not actual SEC data. All accessions, dates and source-text claims in this fixture are invented. Never load this wrapper as live app content.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "sec:0001045810:0001045810-26-999991",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "NVDA: Form 10-Q filed 2026-11-01",
        "published_at": "2026-11-01T20:30:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "filing",
        "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
        "summary": "A filing is listed in SEC submissions. Only filing metadata was retrieved; the document contents, business performance and investment implications have not been analyzed.",
        "facts": [
          {
            "text": "SEC submissions lists form 10-Q.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          },
          {
            "text": "The listed filing date is 2026-11-01.",
            "evidence_ids": [
              "E2"
            ],
            "type": "fact"
          },
          {
            "text": "The accession number is 0001045810-26-999991.",
            "evidence_ids": [
              "E3"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [],
        "bear_case": [],
        "watch_next": [
          "Original filing link (contents not fetched): https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
          "Read the original filing and any exhibits before drawing a company-performance conclusion.",
          "This is a manually refreshed filing feed; no continuous monitoring or alerts are running."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "SEC submissions: form field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "10-Q"
          },
          {
            "id": "E2",
            "title": "SEC submissions: filingDate field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "2026-11-01"
          },
          {
            "id": "E3",
            "title": "SEC submissions: accessionNumber field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "0001045810-26-999991"
          }
        ],
        "coverage": "metadata_only",
        "is_demo": false
      },
      {
        "id": "sec:0001045810:0001045810-26-999992",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "NVDA: Form 8-K/A filed 2026-10-30",
        "published_at": "2026-10-30T15:00:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "filing",
        "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999992/fictional-amendment.htm",
        "summary": "A filing is listed in SEC submissions. Only filing metadata was retrieved; the document contents, business performance and investment implications have not been analyzed.",
        "facts": [
          {
            "text": "SEC submissions lists form 8-K/A.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          },
          {
            "text": "The listed filing date is 2026-10-30.",
            "evidence_ids": [
              "E2"
            ],
            "type": "fact"
          },
          {
            "text": "The accession number is 0001045810-26-999992.",
            "evidence_ids": [
              "E3"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [],
        "bear_case": [],
        "watch_next": [
          "Original filing link (contents not fetched): https://www.sec.gov/Archives/edgar/data/1045810/000104581026999992/fictional-amendment.htm",
          "Read the original filing and any exhibits before drawing a company-performance conclusion.",
          "This is a manually refreshed filing feed; no continuous monitoring or alerts are running."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "SEC submissions: form field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-10-30T15:00:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "8-K/A"
          },
          {
            "id": "E2",
            "title": "SEC submissions: filingDate field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-10-30T15:00:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "2026-10-30"
          },
          {
            "id": "E3",
            "title": "SEC submissions: accessionNumber field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-10-30T15:00:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "0001045810-26-999992"
          }
        ],
        "coverage": "metadata_only",
        "is_demo": false
      }
    ],
    "warnings": [
      "Only filing metadata was retrieved. Filing contents and investment implications have not been analyzed."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "live_partial_errors.json", json: #"""
{
  "fixture_description": "Synthetic wire-contract test; not actual SEC data. All accessions, dates and source-text claims in this fixture are invented. Never load this wrapper as live app content.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "sec:0001045810:0001045810-26-999991",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "NVDA: Form 10-Q filed 2026-11-01",
        "published_at": "2026-11-01T20:30:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "filing",
        "filing_url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
        "summary": "A filing is listed in SEC submissions. Only filing metadata was retrieved; the document contents, business performance and investment implications have not been analyzed.",
        "facts": [
          {
            "text": "SEC submissions lists form 10-Q.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          },
          {
            "text": "The listed filing date is 2026-11-01.",
            "evidence_ids": [
              "E2"
            ],
            "type": "fact"
          },
          {
            "text": "The accession number is 0001045810-26-999991.",
            "evidence_ids": [
              "E3"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [],
        "bear_case": [],
        "watch_next": [
          "Original filing link (contents not fetched): https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
          "Read the original filing and any exhibits before drawing a company-performance conclusion.",
          "This is a manually refreshed filing feed; no continuous monitoring or alerts are running."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "SEC submissions: form field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "10-Q"
          },
          {
            "id": "E2",
            "title": "SEC submissions: filingDate field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "2026-11-01"
          },
          {
            "id": "E3",
            "title": "SEC submissions: accessionNumber field",
            "url": "https://data.sec.gov/submissions/CIK0001045810.json",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "0001045810-26-999991"
          }
        ],
        "coverage": "metadata_only",
        "is_demo": false
      }
    ],
    "warnings": [
      "Only filing metadata was retrieved. Filing contents and investment implications have not been analyzed.",
      "MSFT: SEC submissions unavailable; no sample content was substituted."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "reviewed_analysis.json", json: #"""
{
  "fixture_description": "Synthetic reviewed-analysis wire-contract test; not actual SEC data. Invented text, accession and review state exercise the additive analysis field only. No source acquisition, actual AI output or human approval is claimed. Never load this wrapper as live app content.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "test:synthetic-reviewed-analysis:NVDA:1",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "Synthetic reviewed-analysis wire-state test",
        "published_at": "2026-11-01T20:30:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "earnings",
        "summary": "SYNTHETIC TEST TEXT: Revenue was $12 million for the fictional three-month period.",
        "facts": [
          {
            "text": "SYNTHETIC TEST TEXT: Revenue was $12 million for the fictional three-month period.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [],
        "bear_case": [],
        "watch_next": [
          "Check the complete original source and period definitions before interpreting a real result."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "Synthetic source excerpt used only for contract tests",
            "url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "SYNTHETIC TEST TEXT: Revenue was $12 million for the fictional three-month period. Management said capacity spending may increase. This is not an actual company disclosure."
          }
        ],
        "coverage": "source_excerpt",
        "is_demo": false,
        "analysis": [
          {
            "text": "Capacity spending could affect future cash generation; the excerpt does not establish an outcome. Possible interpretation, not a forecast.",
            "evidence_ids": [
              "E1"
            ],
            "type": "interpretation"
          }
        ]
      }
    ],
    "warnings": [
      "SYNTHETIC CONTRACT TEST ONLY: invented source text and review state, not a published company research report."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "reviewed_comparison.json", json: #"""
{
  "fixture_description": "Synthetic reviewed-comparison wire-contract test; not actual SEC data. Invented comparative table, accession, figures and review state exercise exact Decimal YoY calculations. No acquisition, AI output or human approval is claimed. Never load as live app content. The opaque evidence ID is synthetic, not an acquired-source hash.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "test:synthetic-reviewed-comparison:NVDA:1",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "Synthetic year-over-year comparison wire-state test",
        "published_at": "2026-11-01T20:30:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "earnings",
        "summary": "SYNTHETIC TEST TEXT: Consolidated GAAP revenue in USD millions was 112 for July 1 to September 30, 2026, and 100 for July 1 to September 30, 2025. This is not an actual company disclosure.",
        "facts": [
          {
            "text": "SYNTHETIC TEST TEXT: Consolidated GAAP revenue in USD millions was 112 for July 1 to September 30, 2026, and 100 for July 1 to September 30, 2025. This is not an actual company disclosure.",
            "evidence_ids": [
              "evidence:1111111111111111111111111111111111111111111111111111111111111111"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [],
        "bear_case": [],
        "watch_next": [
          "Inspect the definitions, periods and units before interpreting a real comparison."
        ],
        "sources": [
          {
            "id": "evidence:1111111111111111111111111111111111111111111111111111111111111111",
            "title": "Synthetic comparative source table only",
            "url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-comparison.htm",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "SYNTHETIC TEST TEXT: Consolidated GAAP revenue in USD millions was 112 for July 1 to September 30, 2026, and 100 for July 1 to September 30, 2025. This is not an actual company disclosure."
          }
        ],
        "coverage": "source_excerpt",
        "is_demo": false,
        "analysis": [],
        "comparisons": [
          {
            "id": "calc:synthetic-revenue-yoy",
            "kind": "relative_percent",
            "comparison_basis": "year_over_year",
            "result": "12.00",
            "result_unit": "percent_change",
            "formula": "(current - previous) / previous * 100",
            "rounding": "half_even_2dp",
            "previous": {
              "entity": "0001045810",
              "metric": "Revenue",
              "definition": "Consolidated revenue",
              "unit": "currency",
              "currency": "USD",
              "scale": "1000000",
              "period_type": "quarter",
              "fiscal_period": "Q3",
              "accounting_basis": "GAAP",
              "scope": "consolidated",
              "fact_kind": "actual",
              "citations": [
                {
                  "evidence_id": "evidence:1111111111111111111111111111111111111111111111111111111111111111",
                  "quote": "SYNTHETIC TEST TEXT: Consolidated GAAP revenue in USD millions was 112 for July 1 to September 30, 2026, and 100 for July 1 to September 30, 2025. This is not an actual company disclosure."
                }
              ],
              "id": "fact:synthetic-revenue-2025",
              "value": "100",
              "period_start": "2025-07-01",
              "period_end": "2025-09-30"
            },
            "current": {
              "entity": "0001045810",
              "metric": "Revenue",
              "definition": "Consolidated revenue",
              "unit": "currency",
              "currency": "USD",
              "scale": "1000000",
              "period_type": "quarter",
              "fiscal_period": "Q3",
              "accounting_basis": "GAAP",
              "scope": "consolidated",
              "fact_kind": "actual",
              "citations": [
                {
                  "evidence_id": "evidence:1111111111111111111111111111111111111111111111111111111111111111",
                  "quote": "SYNTHETIC TEST TEXT: Consolidated GAAP revenue in USD millions was 112 for July 1 to September 30, 2026, and 100 for July 1 to September 30, 2025. This is not an actual company disclosure."
                }
              ],
              "id": "fact:synthetic-revenue-2026",
              "value": "112",
              "period_start": "2026-07-01",
              "period_end": "2026-09-30"
            }
          }
        ]
      }
    ],
    "warnings": [
      "SYNTHETIC CONTRACT TEST ONLY: invented source figures and review state, not published company research."
    ]
  }
}
"""# + "\n"),
        ContractFixture(name: "source_excerpt.json", json: #"""
{
  "fixture_description": "Synthetic wire-contract test; not actual SEC data. All accessions, dates and source-text claims in this fixture are invented. Never load this wrapper as live app content. Exercises a future source_excerpt payload permitted by v1; does not represent implemented source ingestion or completed model analysis.",
  "payload": {
    "mode": "live",
    "generated_at": "2026-11-18T20:00:00Z",
    "items": [
      {
        "id": "test:synthetic-source-excerpt:NVDA:1",
        "symbol": "NVDA",
        "company_name": "NVIDIA",
        "title": "Synthetic source-excerpt wire-state test",
        "published_at": "2026-11-01T20:30:00Z",
        "retrieved_at": "2026-11-18T19:55:00Z",
        "kind": "earnings",
        "summary": "The synthetic source excerpt reports revenue of $12 million for a fictional three-month period.",
        "facts": [
          {
            "text": "The synthetic source excerpt states revenue was $12 million for the fictional three-month period.",
            "evidence_ids": [
              "E1"
            ],
            "type": "fact"
          }
        ],
        "bull_case": [
          {
            "text": "Illustrative wire-state interpretation: additional capacity could support future sales if demand persists; that outcome is not established.",
            "evidence_ids": [
              "E1"
            ],
            "type": "interpretation"
          }
        ],
        "bear_case": [
          {
            "text": "Illustrative wire-state interpretation: more spending could pressure cash generation before any capacity benefit appears.",
            "evidence_ids": [
              "E1"
            ],
            "type": "interpretation"
          }
        ],
        "watch_next": [
          "Check the complete original source and period definitions before interpreting a real result."
        ],
        "sources": [
          {
            "id": "E1",
            "title": "Synthetic source excerpt used only for contract tests",
            "url": "https://www.sec.gov/Archives/edgar/data/1045810/000104581026999991/fictional-quarter.htm",
            "published_at": "2026-11-01T20:30:00Z",
            "retrieved_at": "2026-11-18T19:55:00Z",
            "excerpt": "SYNTHETIC TEST TEXT: Revenue was $12 million for the fictional three-month period. Management said capacity spending may increase. This is not an actual company disclosure."
          }
        ],
        "coverage": "source_excerpt",
        "is_demo": false
      }
    ],
    "warnings": [
      "CONTRACT TEST ONLY: source_excerpt is an allowed wire state, not a claim that source-text ingestion or AI research is implemented."
    ]
  }
}
"""# + "\n"),
    ]
}
#endif
