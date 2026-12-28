# What's new in Shipdeck

People read this file: the update window, the What's New sheet in the app, the GitHub release and the website all show it.
One `## x.y.z - yyyy-mm-dd` heading per version, newest first. Below it one or two plain sentences, then the groups
`### New`, `### Improved` and `### Fixed`, each with short points. Say what someone can do now, not what the code does.

## 1.1.0 - 2026-12-29

Shipdeck now ships your products too: it drafts the release, says what is in the way, sends it out after one yes, and checks that people really get it.

### New
- **Products.** Every app, package or site you release in one list: the version people have, what is merged but not out yet, and whether it is ready to ship.
- **The next release, prepared.** Shipdeck picks the version number, writes the notes from what you merged, and leaves out what nobody would notice. Change either one before you ship.
- **Checks with a fix beside them.** A failing run, a missing secret, an open blocker or a version that is taken: each has its button, and Ship waits until they are clear.
- **Read it before it goes out.** Ship first shows the change log the way people will see it. Change it right there, and only then go on.
- **Ship with one yes.** A sheet lists every step in order and shows from which one on people can get it. Then you watch it live, and can stop it.
- **Go on after a failure.** When a release stops halfway, you see the error and whether anyone has it already. Continue from the same step, or take the tag back.
- **Is it really out?** Shipdeck asks your website, update feed, Homebrew, npm, PyPI, crates.io, Docker Hub and GitHub which version people get there, and tells you once when all of them have the new one.
- **A beta first.** Ship a Beta sends out the next version for testing. Its notes and change log wait for the real one.
- **Beta versions, if you want them.** Switch on Get beta versions in Settings, General, and Shipdeck updates to each beta by itself. Everyone else stays on full releases.
- **Themes.** GitHub, Liquid Glass, Bento, Aurora and Graphite, each with its own accents or a color of yours, and a slider for how much of the desktop shows through. Find them in Settings under Appearance, or right-click the sun or moon in the toolbar.

### Improved
- **A share picture that shows its maker.** Shipdeck’s icon and name are large enough to read in a post.
- **Expand All and Fold All.** Two buttons above the changed files, and folded files now sit together without gaps.

### Fixed
- Every open file shows its changes. Before, opening one could leave the others blank.
- Shipdeck quits while What’s New is open, so it no longer holds up logging out or an update.
- **Ship** works when main is protected. The notes go through a small pull request that Shipdeck opens and merges by itself, where it used to stop with “Changes must be made through a pull request”.
- A release no longer waits for a variable or secret that its workflow can do without, such as one with a fallback.
- Change logs with wrapped lines read as whole sentences on the Next release page.
- **Protect Branch** works when GitHub already has a rule with that name. Shipdeck switches it on and adds what is missing, where it used to stop with “Name must be unique”.

## 1.0.0 - 2026-12-27

The first release. All your GitHub accounts, live in one Mac window, from the first commit to the release.

### New
- **Shipped.** Your dashboard for today, this week or this month: what was merged and released, which agent or person wrote it, how long it took, and how that compares with the time before.
- **Share what you shipped.** Copy the summary as Markdown or plain text, or save it as a picture. Private repositories stay out unless you add them.
- **Needs You.** Every pull request that waits for you, from all repositories: reviews, failed checks, requested changes, conflicts and what is ready to merge.
- **One list for every account.** Repositories sort themselves by latest activity, and the ones with running builds stay on top. Pin the ones you want above all others.
- **The live view.** Every run of the last twelve minutes on one timeline, with an estimate of the time left. Collapse it when you need the room.
- **Pull requests, start to finish.** Read the description and the conversation as on GitHub, go through the changed files with every changed word highlighted, comment on a line, review, merge, revert or close.
- **Conflicts, solved in the app.** See both versions side by side with the exact words that differ, pick one, take both or write your own, and commit the merge.
- **Failures you can read.** The lines around the error are next to the button that runs the job again.
- **Actions with full logs.** Search a job's log, run a workflow with the inputs it asks for, and save what a run produced.
- **Insights.** Thirteen checks compare your repositories with GitHub's own guides. Shipdeck fixes what it can after you say yes, and gives you the steps for the rest.
- **Missing files, added for you.** Choose a license or edit the security policy, and Shipdeck opens the pull request.
- **Issues, code, commits and releases.** Open and answer issues, browse and edit files on any branch, see what a commit changed, and write, publish or download a release.
- **Find anything with ⌘K.** Jump to a repository, pull request, issue, file or command by a few letters.
- **Sign in on GitHub.** Enter a short code on github.com and you are in. Shipdeck never sees your password.
- **Light and dark.** Follow your Mac or switch from the toolbar.
- **Updates by themselves.** New versions download in the background and install when you quit or press Restart to Update.
