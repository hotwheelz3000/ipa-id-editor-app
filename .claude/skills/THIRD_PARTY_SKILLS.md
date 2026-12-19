# Third-party Claude skills

These skills in `.claude/skills/` come from open-source repos. Each keeps its upstream license.
Changes made here: an "In this repo" section added at the end of some SKILL.md files, and
ui-ux-pro-max's `scripts/tests/` folder left out. Nothing else was changed.

| Skill folder(s) | Source | Commit | License |
|---|---|---|---|
| `web-design-guidelines/` | https://github.com/vercel-labs/agent-skills | 5a37a63 | MIT (Vercel) |
| `accessibility-scan/`, `accessibility-inspect/`, `accessibility-audit/`, `accessibility-fix/`, `accessibility-diff/`, `shared/` | https://github.com/accesslint/claude-marketplace | 87d9349 | MIT (AccessLint) |
| `ui-ux-pro-max/` | https://github.com/nextlevelbuilder/ui-ux-pro-max-skill | 10c9400 | MIT (Next Level Builder), see `ui-ux-pro-max/LICENSE` |
| `design-brief/`, `information-architecture/`, `design-tokens/` | https://github.com/julianoczkowski/designer-skills | c259656 | Apache 2.0 (Julian Oczkowski), see each folder's `LICENSE` |
| `mobile-app-ui-design/` | https://github.com/ceorkm/mobile-app-ui-design | 0ad61f0 | MIT (ceorkm) |
| `humanizer/` | https://github.com/blader/humanizer | a32f244 | MIT (Siqi Chen) |
| `handoff/` | https://github.com/mattpocock/skills | 3e16bfa | MIT (Matt Pocock) |

The MIT licenses for the Vercel, AccessLint and mobile-app-ui-design skills are stated in those repos' READMEs and
plugin files. Both say the software may be used, copied, modified and redistributed, provided
the copyright notice and license are kept.

## Updating

Pull the newer files from the source repo into the same folder, then re-add the
"In this repo" sections.
