# AGENTS.md

Read CONTRIBUTING.md first.

Unless explicitly overridden below, all instructions from CONTRIBUTING.md apply to AI agents.

## Overrides

- As an AI never ever do not `git commit`, `git push` anything into the git repository without human supervision or being asked to do so
  - Never commit/push/PR without asking first - devs they commits and pushes their own work, always
  - For github no gh commands changing the upstream history without explicit request from human to do so. Even approved this rule resets every session as rest of the rules here and anywhere nested including CONTRIBUTING.md
  - As developers we want to have full control of what is being pushed into git upstream branch
  - As developers we want to revise AI changes, understand them and eventually approve..
- Never run scripts which modify git history or remote state (ie `git-remove-submodule.sh` commits and force-pushes) without asking first.
- Never introduce new 3rd party tools/dependencies without asking for approval.
- Never introduce any breaking change without asking for approval, highlighting it (changelog, docs etc) and without having important reason for doing so.
- Do not put comments everywhere, just in places wherever needed the most and flow cannot be inferred easily other way than reading the comment.
