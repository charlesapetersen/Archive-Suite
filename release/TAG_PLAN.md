# Archive Suite 1.0 tag plan

Use the fresh `archive-suite-v` prefix for every tag in the new public version line.

| Build | Tag |
| --- | --- |
| Closed Beta `1.0.0-beta.1` | `archive-suite-v1.0.0-beta.1` |
| Release candidate `1.0.0-rc.N` | `archive-suite-v1.0.0-rc.N` (replace N with the candidate number) |
| Public `1.0.0` | `archive-suite-v1.0.0` |

The three withdrawn builds retain their original historical refs, `suite-v1.0.0`,
`suite-v1.1.0` and `suite-v1.2.0`. The repository also already has a plain `v1.0.0`.
The new prefix lets releases start at 1.0.0 while retaining the historical refs and their
existing targets. Use version `1.0.0` in the apps and **Archive Suite 1.0.0** as the GitHub release
title. The prefix is only part of the source tag.

1. At each cut, set `VERSION` to the exact suite version and `RELEASE_COMMIT` to the full
   commit SHA recorded for the verified artifacts. Check the commit, the historical refs and
   the proposed tag locally and on origin.

   ```bash
   TAG="archive-suite-v${VERSION}"
   git show --no-patch "$RELEASE_COMMIT"
   git show-ref --tags --verify "refs/tags/$TAG"
   git ls-remote --exit-code --refs --tags origin "refs/tags/$TAG"
   git ls-remote --refs --tags origin 'refs/tags/suite-v1.*' 'refs/tags/v1.0.0'
   ```

   For the proposed tag, a local miss and remote exit 2 mean the name is unused. A remote error
   other than “no match” stops the cut. If a tag exists, inspect its peeled commit and the release
   record. An exact match can be resumed after confirming its recorded inventory. Use a new
   preview number for changed preview bytes. Stop for owner review if the public tag already
   points elsewhere or the recorded bytes differ.

2. After owner Tier-3 approval, record the manifest and create the annotated tag once.

   ```bash
   git tag -a "$TAG" "$RELEASE_COMMIT" -m "Archive Suite $VERSION"
   git rev-parse "refs/tags/$TAG^{commit}"
   ```

   Compare the printed commit to the verified build. Keep Closed Beta and RC tags local while
   the rollout is private. Share the files with named recipients using the
   [release checklist](RELEASE_CHECKLIST.md#7-run-the-owner-gates-and-closed-beta).
   A GitHub prerelease in a public repository is public.

3. For Public 1.0.0, get the verified source commit onto the configured origin through the
   established publication workflow and confirm that commit is reachable from `origin/main`.
   Run the repository secrets guard for the tag too. Verify the destination and push only
   its fully qualified ref, then compare the remote annotated tag and peeled commit to local.

   ```bash
   git push origin "refs/tags/$TAG:refs/tags/$TAG"
   git ls-remote --tags origin "refs/tags/$TAG" "refs/tags/$TAG^{}"
   ```

4. In GitHub Releases, select that existing tag and verify the attached artifacts against the
   approved manifest. Preserve the withdrawn tags as historical refs. If a published build
   must be withdrawn, pause distribution, document the withdrawal, and issue the correction
   under a fresh preview number or a new stable version. Keep the original tag targets intact.
