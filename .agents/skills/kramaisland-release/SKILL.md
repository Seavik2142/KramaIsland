---
name: kramaisland-release
description: >-
  Build, code-sign, locally install, publish GitHub Releases, and deploy the
  Vercel landing page for KramaIsland. Use when building/testing KramaIsland.app
  locally, publishing a new version, or updating kramaisland-landing.vercel.app.
---

# KramaIsland Build, Release & Landing Page Runbook

## 1. Local Build, Code-Sign & Install
Always keep `/Applications/KramaIsland.app` signed with the stable `"KramaIsland Developer"` certificate (`Resources/release-identity.sha1`, SHA-1 `0215d97e01360e110b63a0a7aa372966d1a2ed28`) so macOS TCC permissions survive updates:

```bash
cd /Users/ahzarjy/Documents/KramaIsland
scripts/make-dmg.sh <version>
(pkill -x KramaIsland || true) && sleep 1
rm -rf /Applications/KramaIsland.app
ditto /Users/ahzarjy/Documents/KramaIsland/dist/KramaIsland.app /Applications/KramaIsland.app
codesign --verify --deep --strict /Applications/KramaIsland.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/KramaIsland.app
open /Applications/KramaIsland.app
```

## 2. Publishing a New GitHub Release (`Seavik2142/KramaIsland`)
1. Update `docs/index.html` (eyebrow & `#release-notes-list`) and draft structured bullet release notes (`- **Title** — description`) so both the in-app Update Alert and landing page parse highlights cleanly.
2. Bump versions in `scripts/make-dmg.sh`, `README.md`, and `docs/index.html`, run `scripts/make-dmg.sh <version>`, and update the static DMG MB fallback in `docs/index.html`.
3. Follow the global PR workflow: push changes on `release/v<version>`, open and merge the PR into `main`, then pull `main`.
4. Run `scripts/sign-release-tag.sh "v<version>" <merged-app-commit>` from the app checkout. Use a Git signing key registered with GitHub. After GitHub verifies the tag, create the GitHub Release marked **Latest** with `dist/KramaIsland.dmg` attached:
   ```bash
   gh release create "v<version>" --verify-tag dist/KramaIsland.dmg \
     --title "KramaIsland v<version>" \
     --notes-file <notes-file> \
     --latest
   ```
5. Re-install the signed `v<version>` build into `/Applications/KramaIsland.app` so the local Mac matches the published version.

## 3. Updating & Deploying the Vercel Landing Page
- **Local path:** `/Users/ahzarjy/Documents/landing`
- **GitHub repo:** `DMD-Horror/UI-UX_repo` (GitHub Organization)
- **Vercel project:** `kramaisland-landing` (`project: prj_aqyEjGSnTV68qcDEbmWqxiMukM07`, `teamId: team_h23Lg6YOf40RRJlxF6JRJMUY`, live at `https://kramaisland-landing.vercel.app/`)

Steps:
1. Update `src/data/kramaData.ts` (`APP_META` version/date/dmgSize, prepend `CHANGELOG_ENTRIES`, update architecture/preview code tabs if needed) and `src/App.tsx` (`heroTaglines`).
2. Verify build: `npm run build` (`tsc -b && vite build`).
3. Push via feature branch + Pull Request to `DMD-Horror/UI-UX_repo`, merge to `main`, and grab the merged `main` commit SHA.
4. For a matching website release, run the app repository’s `scripts/sign-release-tag.sh "v<version>" <merged-website-commit>` from the landing checkout. Use `gh release create --verify-tag` for the verified tag.
5. **Trigger Vercel production deploy explicitly** (GitHub Org repos do not auto-deploy on Vercel Hobby): call the `vercel-plugin_vercel` MCP tool `create_deployment` with `project: "prj_aqyEjGSnTV68qcDEbmWqxiMukM07"`, `teamId: "team_h23Lg6YOf40RRJlxF6JRJMUY"`, `target: "production"`, `forceNew: "1"`, and `gitSource` (`type: "github"`, `org: "DMD-Horror"`, `repo: "UI-UX_repo"`, `ref: "main"`, `sha: "<merged-sha>"`).
6. Poll `get_deployment` until `state == "READY"` and verify `https://kramaisland-landing.vercel.app/` serves the new Vite asset bundle.

## 4. Hard-Won Technical Guardrails
- **SwiftUI animations in `NSHostingView` panels:** Never reset `@State` to `0` and immediately call `withAnimation { state = 1 }` synchronously inside `.onAppear` (SwiftUI coalesces frame 0), and do not rely on `withAnimation` to interpolate `LinearGradient` stop locations. Drive smooth 120 Hz animations with `TimelineView(.animation)` + `Canvas` using a shared `Date` start timestamp from `IslandState`.
- **Synthesized PCM audio buffers:** Apply raised-cosine micro fade-in and fade-out *after* DC-offset subtraction so buffers start and end at exact `0.0000` with zero boundary clicks; pause `AVAudioEngine` on idle to maintain `0%` background CPU.
- **Tailwind CSS v4 (landing page):** Place custom button/component classes (e.g., `.krama-pill-btn`) inside `@layer components` in `src/index.css` so responsive utilities like `hidden sm:inline-flex` are never overridden by unlayered styles.
