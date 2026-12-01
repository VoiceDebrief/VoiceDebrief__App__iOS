import Foundation

/// A made-up decision to try the screen with, before any vault is open: seven files copied verbatim from the web
/// CRM's own demo bundle (AgentiCCells__Cell__Email, crm/site/demo/twin.json, its decision o03 written by
/// sim/demo-decision.mjs). Every file says `"synthetic": true`; the company and people are on reserved example domains.
enum MadeUpDecision {
    static let files: [String: String] = [
        "manifest.json": #"""
{
  "schema": "demo.twin/1",
  "synthetic": true,
  "seed": 20261123,
  "generator": "AgentiCCells__Cell__Email sim/build-demo-vault.mjs@a69d321",
  "generated_at": "2026-11-23T12:00:00Z",
  "counts": {
    "orgs": 8,
    "people": 16,
    "threads": 32,
    "messages": 55,
    "drafts": 12
  }
}
"""#,
        "crm/stages.json": #"""
{
  "schema": "crm.stages/1",
  "synthetic": true,
  "stages": [
    {
      "id": "new",
      "name": "New"
    },
    {
      "id": "contacted",
      "name": "Contacted"
    },
    {
      "id": "talking",
      "name": "Talking"
    },
    {
      "id": "proposal",
      "name": "Proposal"
    },
    {
      "id": "won",
      "name": "Won"
    },
    {
      "id": "parked",
      "name": "Parked"
    }
  ]
}
"""#,
        "orgs/o03.json": #"""
{
  "schema": "demo.org/1",
  "synthetic": true,
  "id": "o03",
  "name": "Example Security (demo)",
  "domain": "security.example.net",
  "kind": "prospect"
}
"""#,
        "people/p03.json": #"""
{
  "schema": "demo.person/1",
  "synthetic": true,
  "id": "p03",
  "name": "Hugo Brandt",
  "first": "Hugo",
  "emails": [
    "hugo.brandt@security.example.net"
  ],
  "org": "o03",
  "role": "CTO",
  "kind": "prospect"
}
"""#,
        "people/p11.json": #"""
{
  "schema": "demo.person/1",
  "synthetic": true,
  "id": "p11",
  "name": "Inês Costa",
  "first": "Inês",
  "emails": [
    "ines.costa@security.example.net"
  ],
  "org": "o03",
  "role": "CISO",
  "kind": "prospect",
  "met": "Web Summit 2026"
}
"""#,
        "crm/leads/o03.json": #"""
{
  "schema": "crm.lead/1",
  "synthetic": true,
  "org": "o03",
  "stage": "new",
  "owner": "Owner B",
  "next_step": "Find the right person",
  "next_step_due": "2026-12-03",
  "updated_at": "2026-11-15T12:00:00Z"
}
"""#,
        "crm/decisions/o03.json": #"""
{
  "schema": "crm.decision/1",
  "synthetic": true,
  "org": "o03",
  "question": "Offer Example Security (demo) a four-week pilot?",
  "options": [
    {
      "id": "yes",
      "label": "Yes, offer the pilot",
      "then": "Owner B sends the pilot terms this week"
    },
    {
      "id": "no",
      "label": "No",
      "then": "park the lead and say why"
    },
    {
      "id": "later",
      "label": "Ask again in January",
      "then": "the lead waits"
    }
  ],
  "recommendation": "yes",
  "why": "They asked twice, the right person is now known, and a pilot costs us little.",
  "context": [
    "Two replies in November, both asking about a trial (made up for the demo).",
    "No contract or price agreed; a pilot is free for four weeks.",
    "Owner B has room this week; nobody else is waiting on Owner B."
  ],
  "blocks": [
    "p03",
    "p11"
  ],
  "asked_by": "Owner B",
  "asked_at": "2026-11-21T12:00:00Z",
  "due": "2026-11-25"
}
"""#,
    ]

    static var data: [String: Data] { files.mapValues { Data($0.utf8) } }
}
