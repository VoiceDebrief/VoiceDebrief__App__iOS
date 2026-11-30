# Now (30 November 2026)

- First pass written on branch `work/sgit-ios-cell` under `cell/`: the state of the app, the GitHub and AWS specs, the backlog, the team.
- Waiting on Dinis: the GitHub App's client id, the AWS choice (with a.conductor.aws), a yes to the team.
- Blocked: the cell repository exists and this session can push to it, but its signing setup (`tools/setup-signing.sh`, `sgit pki keygen`) is refused by the permission check here; the files move over once it runs. Reading `SovereignWebsite/Site__Platform__AWS` is also refused.
- Next without Dinis: S0 (branch check), G0 (record GitHub responses, needs a throwaway app), A1 (SigV4 against AWS's vectors).
