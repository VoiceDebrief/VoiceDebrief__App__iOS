// Copied verbatim from SovereignWebsite/Site__Tool__CRM at 643656b, crm/tests/fixtures/agent-tools/ (made-up data,
// by cl-1.crm.llm): sha256 expected.json e1cdf1e9c357b957..., vault-o03.json e85176ccfd1a092f..., vault-many.json fec7c42b3eb8ff1f....
// Regenerate by copying the files again; never edit by hand.
enum AgentToolsFixture {
    static let expected = #"""
{
 "schema": "crm.agent-tools.expected/1",
 "now": "2026-12-01T12:00:00Z",
 "rules": "Short plain text; at most 40 rows, then \"and N more.\"; at most 4,000 characters, cut at a whole row; secret-shaped text as [hidden] (llm.mjs unsecret).",
 "calls": [
  {
   "vault": "vault-o03.json",
   "tool": "crm_summary",
   "args": {},
   "text": "This CRM vault holds made-up data only. 1 company and 2 people. Leads by stage: 1 New. 1 decision waits for an answer. Today is 2026-12-01."
  },
  {
   "vault": "vault-o03.json",
   "tool": "board",
   "args": {
    "stage": ""
   },
   "text": "Example Security (demo): New; owner Owner B; next step: Find the right person; due 2026-12-03"
  },
  {
   "vault": "vault-o03.json",
   "tool": "board",
   "args": {
    "stage": "Moon"
   },
   "text": "There is no stage called Moon. The stages are: New, Contacted, Talking, Proposal, Done, Parked."
  },
  {
   "vault": "vault-o03.json",
   "tool": "board",
   "args": {
    "stage": "Proposal"
   },
   "text": "No company is at that stage."
  },
  {
   "vault": "vault-o03.json",
   "tool": "company",
   "args": {
    "name_or_id": "example security"
   },
   "text": "Example Security (demo) (id o03)\nkind: prospect\ndomain: security.example.net\nlead: Example Security (demo): New; owner Owner B; next step: Find the right person; due 2026-12-03\nperson: Hugo Brandt, CTO\nperson: Inês Costa, CISO\ndecision: Offer Example Security (demo) a four-week pilot? (waiting for an answer)"
  },
  {
   "vault": "vault-o03.json",
   "tool": "company",
   "args": {
    "name_or_id": "nobody"
   },
   "text": "No company matches nobody."
  },
  {
   "vault": "vault-o03.json",
   "tool": "decisions",
   "args": {
    "open_only": true
   },
   "text": "o03: Offer Example Security (demo) a four-week pilot? [Yes, offer the pilot / No / Ask again in January] recommended: Yes, offer the pilot; due 2026-11-25"
  },
  {
   "vault": "vault-o03.json",
   "tool": "decisions",
   "args": {
    "open_only": false
   },
   "text": "o03: Offer Example Security (demo) a four-week pilot? [Yes, offer the pilot / No / Ask again in January] recommended: Yes, offer the pilot; due 2026-11-25"
  },
  {
   "vault": "vault-o03.json",
   "tool": "decision",
   "args": {
    "id": "o03"
   },
   "text": "Offer Example Security (demo) a four-week pilot? (about Example Security (demo))\noption: Yes, offer the pilot, then Owner B sends the pilot terms this week\noption: No, then park the lead and say why\noption: Ask again in January, then the lead waits\nwhy: They asked twice, the right person is now known, and a pilot costs us little.\ncontext: Two replies in November, both asking about a trial (made up for the demo).\ncontext: No contract or price agreed; a pilot is free for four weeks.\ncontext: Owner B has room this week; nobody else is waiting on Owner B.\nwaiting on it: Hugo Brandt, Inês Costa\nasked by Owner B\nNot answered yet."
  },
  {
   "vault": "vault-o03.json",
   "tool": "decision",
   "args": {
    "id": "nothing like it"
   },
   "text": "No decision matches nothing like it."
  },
  {
   "vault": "vault-o03.json",
   "tool": "find_person",
   "args": {
    "name": "inês"
   },
   "text": "Inês Costa, CISO at Example Security (demo); met at Web Summit 2026"
  },
  {
   "vault": "vault-o03.json",
   "tool": "find_person",
   "args": {
    "name": "ines"
   },
   "text": "Inês Costa, CISO at Example Security (demo); met at Web Summit 2026"
  },
  {
   "vault": "vault-o03.json",
   "tool": "find_person",
   "args": {
    "name": "zoe"
   },
   "text": "Nobody called zoe."
  },
  {
   "vault": "vault-o03.json",
   "tool": "due",
   "args": {
    "days": 2
   },
   "text": "Example Security (demo): New; owner Owner B; next step: Find the right person; due 2026-12-03"
  },
  {
   "vault": "vault-o03.json",
   "tool": "due",
   "args": {
    "days": 1
   },
   "text": "Nothing is due in the next 1 day."
  },
  {
   "vault": "vault-many.json",
   "tool": "crm_summary",
   "args": {},
   "text": "Example Many (made up) holds made-up data only. Made up for the shared agent-tools tests. 45 companies and 2 people. Leads by stage: 43 New, 1 Talking, 1 Done. No decision waits for an answer. 1 next step is overdue. Today is 2026-12-01."
  },
  {
   "vault": "vault-many.json",
   "tool": "board",
   "args": {
    "stage": ""
   },
   "text": "Example Many 03: New; owner Owner A; next step: Use the code [hidden] to log in; due 2026-12-02\nExample Many 04: New; owner Owner A; next step: Say hello; due 2026-12-14\nExample Many 05: New; owner Owner A; next step: Say hello; due 2026-12-15\nExample Many 06: New; owner Owner A; next step: Say hello; due 2026-12-16\nExample Many 07: New; owner Owner A; next step: Say hello; due 2026-12-17\nExample Many 08: New; owner Owner A; next step: Say hello; due 2026-12-18\nExample Many 09: New; owner Owner A; next step: Say hello; due 2026-12-19\nExample Many 10: New; owner Owner A; next step: Say hello; due 2026-12-20\nExample Many 11: New; owner Owner A; next step: Say hello; due 2026-12-21\nExample Many 12: New; owner Owner A; next step: Say hello; due 2026-12-22\nExample Many 13: New; owner Owner A; next step: Say hello; due 2026-12-23\nExample Many 14: New; owner Owner A; next step: Say hello; due 2026-12-24\nExample Many 15: New; owner Owner A; next step: Say hello; due 2026-12-10\nExample Many 16: New; owner Owner A; next step: Say hello; due 2026-12-11\nExample Many 17: New; owner Owner A; next step: Say hello; due 2026-12-12\nExample Many 18: New; owner Owner A; next step: Say hello; due 2026-12-13\nExample Many 19: New; owner Owner A; next step: Say hello; due 2026-12-14\nExample Many 20: New; owner Owner A; next step: Say hello; due 2026-12-15\nExample Many 21: New; owner Owner A; next step: Say hello; due 2026-12-16\nExample Many 22: New; owner Owner A; next step: Say hello; due 2026-12-17\nExample Many 23: New; owner Owner A; next step: Say hello; due 2026-12-18\nExample Many 24: New; owner Owner A; next step: Say hello; due 2026-12-19\nExample Many 25: New; owner Owner A; next step: Say hello; due 2026-12-20\nExample Many 26: New; owner Owner A; next step: Say hello; due 2026-12-21\nExample Many 27: New; owner Owner A; next step: Say hello; due 2026-12-22\nExample Many 28: New; owner Owner A; next step: Say hello; due 2026-12-23\nExample Many 29: New; owner Owner A; next step: Say hello; due 2026-12-24\nExample Many 30: New; owner Owner A; next step: Say hello; due 2026-12-10\nExample Many 31: New; owner Owner A; next step: Say hello; due 2026-12-11\nExample Many 32: New; owner Owner A; next step: Say hello; due 2026-12-12\nExample Many 33: New; owner Owner A; next step: Say hello; due 2026-12-13\nExample Many 34: New; owner Owner A; next step: Say hello; due 2026-12-14\nExample Many 35: New; owner Owner A; next step: Say hello; due 2026-12-15\nExample Many 36: New; owner Owner A; next step: Say hello; due 2026-12-16\nExample Many 37: New; owner Owner A; next step: Say hello; due 2026-12-17\nExample Many 38: New; owner Owner A; next step: Say hello; due 2026-12-18\nExample Many 39: New; owner Owner A; next step: Say hello; due 2026-12-19\nExample Many 40: New; owner Owner A; next step: Say hello; due 2026-12-20\nExample Many 41: New; owner Owner A; next step: Say hello; due 2026-12-21\nExample Many 42: New; owner Owner A; next step: Say hello; due 2026-12-22\nand 5 more."
  },
  {
   "vault": "vault-many.json",
   "tool": "board",
   "args": {
    "stage": "talking"
   },
   "text": "Example Many 01: Talking; owner Owner A; next step: Send the deck; due 2026-11-28 (overdue)"
  },
  {
   "vault": "vault-many.json",
   "tool": "company",
   "args": {
    "name_or_id": "m03"
   },
   "text": "Example Many 03 (id m03)\nkind: prospect\ndomain: many03.example.org\nlead: Example Many 03: New; owner Owner A; next step: Use the code [hidden] to log in; due 2026-12-02"
  },
  {
   "vault": "vault-many.json",
   "tool": "decisions",
   "args": {
    "open_only": true
   },
   "text": "No decision waits for an answer."
  },
  {
   "vault": "vault-many.json",
   "tool": "decisions",
   "args": {
    "open_only": false
   },
   "text": "m02: Close Example Many 02? [Yes / No] recommended: Yes; due 2026-11-25; answered Yes by Owner A"
  },
  {
   "vault": "vault-many.json",
   "tool": "decision",
   "args": {
    "id": "m02"
   },
   "text": "Close Example Many 02? (about Example Many 02)\noption: Yes\noption: No\nasked by Owner A\nAnswered Yes by Owner A on 2026-11-24: done."
  },
  {
   "vault": "vault-many.json",
   "tool": "find_person",
   "args": {
    "name": "ana"
   },
   "text": "Ana Example, CEO at Example Many 01\nAna Other at Example Many 02"
  },
  {
   "vault": "vault-many.json",
   "tool": "due",
   "args": {
    "days": 1
   },
   "text": "Example Many 01: Talking; owner Owner A; next step: Send the deck; due 2026-11-28 (overdue)\nExample Many 03: New; owner Owner A; next step: Use the code [hidden] to log in; due 2026-12-02"
  },
  {
   "vault": "vault-many.json",
   "tool": "due",
   "args": {
    "days": 0
   },
   "text": "Example Many 01: Talking; owner Owner A; next step: Send the deck; due 2026-11-28 (overdue)"
  }
 ]
}

"""#

    static let vaultO03 = #"""
{
 "schema": "crm.agent-tools.vault/1",
 "synthetic": true,
 "about": "Made up: the demo's company o03 (Example Security), its two people, lead and decision; the stage 'won' is named Done and marked done. Shared with crm.ios.",
 "now": "2026-12-01T12:00:00Z",
 "files": {
  "manifest.json": "{\"schema\": \"crm.vault/1\", \"synthetic\": true}",
  "crm/stages.json": "{\"schema\": \"crm.stages/1\", \"synthetic\": true, \"stages\": [{\"id\": \"new\", \"name\": \"New\"}, {\"id\": \"contacted\", \"name\": \"Contacted\"}, {\"id\": \"talking\", \"name\": \"Talking\"}, {\"id\": \"proposal\", \"name\": \"Proposal\"}, {\"id\": \"won\", \"name\": \"Done\", \"done\": true}, {\"id\": \"parked\", \"name\": \"Parked\"}]}",
  "orgs/o03.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"o03\",\n  \"name\": \"Example Security (demo)\",\n  \"domain\": \"security.example.net\",\n  \"kind\": \"prospect\"\n}\n",
  "people/p03.json": "{\n  \"schema\": \"demo.person/1\",\n  \"synthetic\": true,\n  \"id\": \"p03\",\n  \"name\": \"Hugo Brandt\",\n  \"first\": \"Hugo\",\n  \"emails\": [\n    \"hugo.brandt@security.example.net\"\n  ],\n  \"org\": \"o03\",\n  \"role\": \"CTO\",\n  \"kind\": \"prospect\"\n}\n",
  "people/p11.json": "{\n  \"schema\": \"demo.person/1\",\n  \"synthetic\": true,\n  \"id\": \"p11\",\n  \"name\": \"Inês Costa\",\n  \"first\": \"Inês\",\n  \"emails\": [\n    \"ines.costa@security.example.net\"\n  ],\n  \"org\": \"o03\",\n  \"role\": \"CISO\",\n  \"kind\": \"prospect\",\n  \"met\": \"Web Summit 2026\"\n}\n",
  "crm/leads/o03.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"o03\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner B\",\n  \"next_step\": \"Find the right person\",\n  \"next_step_due\": \"2026-12-03\",\n  \"updated_at\": \"2026-11-15T12:00:00Z\"\n}\n",
  "crm/decisions/o03.json": "{\n  \"schema\": \"crm.decision/1\",\n  \"synthetic\": true,\n  \"org\": \"o03\",\n  \"question\": \"Offer Example Security (demo) a four-week pilot?\",\n  \"options\": [\n    {\n      \"id\": \"yes\",\n      \"label\": \"Yes, offer the pilot\",\n      \"then\": \"Owner B sends the pilot terms this week\"\n    },\n    {\n      \"id\": \"no\",\n      \"label\": \"No\",\n      \"then\": \"park the lead and say why\"\n    },\n    {\n      \"id\": \"later\",\n      \"label\": \"Ask again in January\",\n      \"then\": \"the lead waits\"\n    }\n  ],\n  \"recommendation\": \"yes\",\n  \"why\": \"They asked twice, the right person is now known, and a pilot costs us little.\",\n  \"context\": [\n    \"Two replies in November, both asking about a trial (made up for the demo).\",\n    \"No contract or price agreed; a pilot is free for four weeks.\",\n    \"Owner B has room this week; nobody else is waiting on Owner B.\"\n  ],\n  \"blocks\": [\n    \"p03\",\n    \"p11\"\n  ],\n  \"asked_by\": \"Owner B\",\n  \"asked_at\": \"2026-11-21T12:00:00Z\",\n  \"due\": \"2026-11-25\"\n}\n"
 }
}
"""#

    static let vaultMany = #"""
{
 "schema": "crm.agent-tools.vault/1",
 "synthetic": true,
 "about": "Made up: 45 companies at reserved example domains, for limits, overdue, done and [hidden].",
 "now": "2026-12-01T12:00:00Z",
 "files": {
  "manifest.json": "{\n  \"schema\": \"crm.vault/1\",\n  \"synthetic\": true,\n  \"name\": \"Example Many (made up)\",\n  \"about\": \"Made up for the shared agent-tools tests\"\n}\n",
  "crm/stages.json": "{\n  \"schema\": \"crm.stages/1\",\n  \"synthetic\": true,\n  \"stages\": [\n    {\n      \"id\": \"new\",\n      \"name\": \"New\"\n    },\n    {\n      \"id\": \"talking\",\n      \"name\": \"Talking\"\n    },\n    {\n      \"id\": \"won\",\n      \"name\": \"Done\",\n      \"done\": true\n    },\n    {\n      \"id\": \"parked\",\n      \"name\": \"Parked\"\n    }\n  ]\n}\n",
  "orgs/m01.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m01\",\n  \"name\": \"Example Many 01\",\n  \"domain\": \"many01.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m01.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m01\",\n  \"stage\": \"talking\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Send the deck\",\n  \"next_step_due\": \"2026-11-28\"\n}\n",
  "orgs/m02.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m02\",\n  \"name\": \"Example Many 02\",\n  \"domain\": \"many02.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m02.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m02\",\n  \"stage\": \"won\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Nothing more\",\n  \"next_step_due\": \"2026-11-20\"\n}\n",
  "orgs/m03.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m03\",\n  \"name\": \"Example Many 03\",\n  \"domain\": \"many03.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m03.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m03\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Use the code k1.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA to log in\",\n  \"next_step_due\": \"2026-12-02\"\n}\n",
  "orgs/m04.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m04\",\n  \"name\": \"Example Many 04\",\n  \"domain\": \"many04.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m04.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m04\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-14\"\n}\n",
  "orgs/m05.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m05\",\n  \"name\": \"Example Many 05\",\n  \"domain\": \"many05.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m05.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m05\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-15\"\n}\n",
  "orgs/m06.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m06\",\n  \"name\": \"Example Many 06\",\n  \"domain\": \"many06.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m06.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m06\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-16\"\n}\n",
  "orgs/m07.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m07\",\n  \"name\": \"Example Many 07\",\n  \"domain\": \"many07.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m07.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m07\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-17\"\n}\n",
  "orgs/m08.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m08\",\n  \"name\": \"Example Many 08\",\n  \"domain\": \"many08.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m08.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m08\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-18\"\n}\n",
  "orgs/m09.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m09\",\n  \"name\": \"Example Many 09\",\n  \"domain\": \"many09.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m09.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m09\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-19\"\n}\n",
  "orgs/m10.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m10\",\n  \"name\": \"Example Many 10\",\n  \"domain\": \"many10.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m10.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m10\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-20\"\n}\n",
  "orgs/m11.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m11\",\n  \"name\": \"Example Many 11\",\n  \"domain\": \"many11.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m11.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m11\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-21\"\n}\n",
  "orgs/m12.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m12\",\n  \"name\": \"Example Many 12\",\n  \"domain\": \"many12.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m12.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m12\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-22\"\n}\n",
  "orgs/m13.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m13\",\n  \"name\": \"Example Many 13\",\n  \"domain\": \"many13.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m13.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m13\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-23\"\n}\n",
  "orgs/m14.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m14\",\n  \"name\": \"Example Many 14\",\n  \"domain\": \"many14.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m14.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m14\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-24\"\n}\n",
  "orgs/m15.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m15\",\n  \"name\": \"Example Many 15\",\n  \"domain\": \"many15.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m15.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m15\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-10\"\n}\n",
  "orgs/m16.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m16\",\n  \"name\": \"Example Many 16\",\n  \"domain\": \"many16.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m16.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m16\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-11\"\n}\n",
  "orgs/m17.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m17\",\n  \"name\": \"Example Many 17\",\n  \"domain\": \"many17.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m17.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m17\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-12\"\n}\n",
  "orgs/m18.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m18\",\n  \"name\": \"Example Many 18\",\n  \"domain\": \"many18.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m18.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m18\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-13\"\n}\n",
  "orgs/m19.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m19\",\n  \"name\": \"Example Many 19\",\n  \"domain\": \"many19.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m19.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m19\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-14\"\n}\n",
  "orgs/m20.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m20\",\n  \"name\": \"Example Many 20\",\n  \"domain\": \"many20.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m20.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m20\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-15\"\n}\n",
  "orgs/m21.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m21\",\n  \"name\": \"Example Many 21\",\n  \"domain\": \"many21.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m21.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m21\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-16\"\n}\n",
  "orgs/m22.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m22\",\n  \"name\": \"Example Many 22\",\n  \"domain\": \"many22.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m22.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m22\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-17\"\n}\n",
  "orgs/m23.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m23\",\n  \"name\": \"Example Many 23\",\n  \"domain\": \"many23.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m23.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m23\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-18\"\n}\n",
  "orgs/m24.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m24\",\n  \"name\": \"Example Many 24\",\n  \"domain\": \"many24.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m24.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m24\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-19\"\n}\n",
  "orgs/m25.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m25\",\n  \"name\": \"Example Many 25\",\n  \"domain\": \"many25.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m25.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m25\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-20\"\n}\n",
  "orgs/m26.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m26\",\n  \"name\": \"Example Many 26\",\n  \"domain\": \"many26.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m26.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m26\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-21\"\n}\n",
  "orgs/m27.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m27\",\n  \"name\": \"Example Many 27\",\n  \"domain\": \"many27.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m27.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m27\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-22\"\n}\n",
  "orgs/m28.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m28\",\n  \"name\": \"Example Many 28\",\n  \"domain\": \"many28.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m28.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m28\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-23\"\n}\n",
  "orgs/m29.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m29\",\n  \"name\": \"Example Many 29\",\n  \"domain\": \"many29.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m29.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m29\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-24\"\n}\n",
  "orgs/m30.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m30\",\n  \"name\": \"Example Many 30\",\n  \"domain\": \"many30.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m30.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m30\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-10\"\n}\n",
  "orgs/m31.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m31\",\n  \"name\": \"Example Many 31\",\n  \"domain\": \"many31.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m31.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m31\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-11\"\n}\n",
  "orgs/m32.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m32\",\n  \"name\": \"Example Many 32\",\n  \"domain\": \"many32.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m32.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m32\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-12\"\n}\n",
  "orgs/m33.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m33\",\n  \"name\": \"Example Many 33\",\n  \"domain\": \"many33.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m33.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m33\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-13\"\n}\n",
  "orgs/m34.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m34\",\n  \"name\": \"Example Many 34\",\n  \"domain\": \"many34.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m34.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m34\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-14\"\n}\n",
  "orgs/m35.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m35\",\n  \"name\": \"Example Many 35\",\n  \"domain\": \"many35.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m35.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m35\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-15\"\n}\n",
  "orgs/m36.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m36\",\n  \"name\": \"Example Many 36\",\n  \"domain\": \"many36.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m36.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m36\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-16\"\n}\n",
  "orgs/m37.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m37\",\n  \"name\": \"Example Many 37\",\n  \"domain\": \"many37.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m37.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m37\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-17\"\n}\n",
  "orgs/m38.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m38\",\n  \"name\": \"Example Many 38\",\n  \"domain\": \"many38.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m38.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m38\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-18\"\n}\n",
  "orgs/m39.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m39\",\n  \"name\": \"Example Many 39\",\n  \"domain\": \"many39.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m39.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m39\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-19\"\n}\n",
  "orgs/m40.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m40\",\n  \"name\": \"Example Many 40\",\n  \"domain\": \"many40.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m40.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m40\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-20\"\n}\n",
  "orgs/m41.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m41\",\n  \"name\": \"Example Many 41\",\n  \"domain\": \"many41.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m41.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m41\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-21\"\n}\n",
  "orgs/m42.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m42\",\n  \"name\": \"Example Many 42\",\n  \"domain\": \"many42.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m42.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m42\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-22\"\n}\n",
  "orgs/m43.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m43\",\n  \"name\": \"Example Many 43\",\n  \"domain\": \"many43.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m43.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m43\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-23\"\n}\n",
  "orgs/m44.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m44\",\n  \"name\": \"Example Many 44\",\n  \"domain\": \"many44.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m44.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m44\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-24\"\n}\n",
  "orgs/m45.json": "{\n  \"schema\": \"demo.org/1\",\n  \"synthetic\": true,\n  \"id\": \"m45\",\n  \"name\": \"Example Many 45\",\n  \"domain\": \"many45.example.org\",\n  \"kind\": \"prospect\"\n}\n",
  "crm/leads/m45.json": "{\n  \"schema\": \"crm.lead/1\",\n  \"synthetic\": true,\n  \"org\": \"m45\",\n  \"stage\": \"new\",\n  \"owner\": \"Owner A\",\n  \"next_step\": \"Say hello\",\n  \"next_step_due\": \"2026-12-10\"\n}\n",
  "people/q01.json": "{\n  \"schema\": \"demo.person/1\",\n  \"synthetic\": true,\n  \"id\": \"q01\",\n  \"name\": \"Ana Example\",\n  \"org\": \"m01\",\n  \"role\": \"CEO\"\n}\n",
  "people/q02.json": "{\n  \"schema\": \"demo.person/1\",\n  \"synthetic\": true,\n  \"id\": \"q02\",\n  \"name\": \"Ana Other\",\n  \"org\": \"m02\"\n}\n",
  "crm/decisions/m02.json": "{\n  \"schema\": \"crm.decision/1\",\n  \"synthetic\": true,\n  \"org\": \"m02\",\n  \"question\": \"Close Example Many 02?\",\n  \"options\": [\n    {\n      \"id\": \"yes\",\n      \"label\": \"Yes\"\n    },\n    {\n      \"id\": \"no\",\n      \"label\": \"No\"\n    }\n  ],\n  \"recommendation\": \"yes\",\n  \"asked_by\": \"Owner A\",\n  \"asked_at\": \"2026-11-20T10:00:00Z\",\n  \"due\": \"2026-11-25\",\n  \"answer\": {\n    \"option\": \"yes\",\n    \"by\": \"Owner A\",\n    \"at\": \"2026-11-24T09:00:00Z\",\n    \"note\": \"done\"\n  }\n}\n"
 }
}

"""#

}
