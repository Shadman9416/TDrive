# Plan: Gemini access to TDrive
1. Config: add `tdrive` to PROJECTS with repo, branch, remote, state file, gh slug, areas. Make tools_git/git_push read branch+remote from config (app/api unchanged). Check: existing app/api e2e still passes.
2. Jail: tdrive rules (blocked + write-protected lists above). Check: probes for .git, node_modules, build.gradle, go.mod, package.json, .env, upstream-ish paths.
3. Gate: scope argument, per-area commands, per-area gate records, push requires touched areas. Check: run flutter + go + web gates through the connector on current HEAD.
4. Tools: ci_status/list_releases slug, publish_release/restart_* refused for tdrive; sandbox paths + PATH for go/node. Check: e2e through the public URL, restart service.
5. Housekeeping: handle the 2 untracked briefs/ files (Shadman's call); verify clean tree. Check: git_push dry guard refuses with a dirty tree, accepts a clean one (no real push).
6. Gemini prompt update. No push without Shadman's ok.
