# User Guide

What every user can do in this application, and what role they need to do it.

This guide is organized in two parts:

1. **Roles** — the glossary of who can do what, in plain terms.
2. **Functionality** — every feature reachable from the UI, with the role gate noted alongside it. UI-first walkthrough; an "API extras" appendix at the end covers anything users can't reach through the dashboard.

---

## 1. Roles

Roles in this app come from three sources: a flag on the `users` row, membership in a built-in `Group`, or a flag on a link table (`project_users`, `task_users`). Along one line, higher roles grant lower ones: a system admin is implicitly a portal manager, and a portal manager is owner, and so admin, of every project and of every task in it. Project manager is, for now, the same role as portal manager (below).

### System-level roles

| Role | Source | What it implies |
|---|---|---|
| **System admin** | `users.admin = true` | Top of the hierarchy. Implies *every* role below. No screen grants it: `bin/rails users:grant_admin EMAIL=…` (and `users:revoke_admin`) does, and the security log records it — as it does a change made in a Rails console with `update`. |
| **Portal manager** | Membership in the `Portal Managers` group<br>OR system admin | Implies project owner of every project, and so project admin and task admin everywhere. Also: create access links for anyone below portal manager, and change any kit type. Not everything an admin can do — groups, features, workflows and deleting projects stay admin-only. |
| **Project manager** | Currently: portal manager | **Currently the same as portal manager** — see *Project manager, held in reserve* below. The pages and checks that ask for a project manager (creating projects and kit types, reading every project, task, kit and transcript, the workflow list) are therefore open to portal managers and admins. |

The `Portal Managers` group is an arbitrary `Group` row whose name is matched against by `User#portal_manager?`. Anyone in it gets the role; the group is managed via the **Groups** dashboard tab, which only a system admin can change — so in practice granting the role takes an admin.

#### Project manager, held in reserve

The app was built with a separate project manager role: someone who could create projects (becoming their owner) and kit types, and read everything, but had no role on anyone else's project — they could look but not change. In practice it overlapped the other roles too much to be worth a separate grant, so `project_manager?` now just asks `portal_manager?` (in `SessionsHelper` and `User`). Membership of the `Project Managers` group, if it exists, grants nothing extra.

The role still exists in principle: every check that asks for it is still in place, and the narrower rules it had (a project manager may change a kit type only when they administer every task that uses it; invite people only into projects they administer) are still in the code, just not reachable. To bring the distinction back, make `User#project_manager?` check membership of the `Project Managers` group again (the line is in its comment) and have `SessionsHelper#project_manager?` return `current_user.project_manager? || portal_manager?`; the tests skipped with *"project manager is currently the same as portal manager"* cover the narrower rules and should be re-enabled.

### Project-level roles

These come from a row in `project_users` linking a User to a Project, with two boolean flags.

| Role | Source | What it implies |
|---|---|---|
| **Project member** | A `project_users` row exists for this user × project | Read access to the project (its tasks, its members). Can be drilled into from the dashboard's **Projects** tab. |
| **Project admin** | `project_users.admin = true`<br>OR project owner of this project<br>OR portal manager (transitively) | Can create and delete tasks within it, add and remove project members, and everything a task admin can do on each of its tasks (including setting kit_type and workflow). Can't edit the project itself — that's the owner's. |
| **Project owner** | `project_users.owner = true`<br>OR portal manager (transitively) | Can edit the project (name and its other fields), and make any member an owner or an admin, or take that away — the only way anyone becomes a project admin. A project can have several owners; there's no single-owner transfer. Owners are also project admins by definition. Deleting a project takes a system admin. |

A project member who isn't admin/owner is read-only at the project level — they can see what's there but not change anything.

On an instance with **per-project S3** turned on (§2.6), project membership is also what lets you *read* the project's files in S3. Owning or administering the project does not by itself let you *write* them — see **Upload task member** below.

### Task-level roles

These come from a row in `task_users` linking a User to a Task, with one boolean flag.

| Role | Source | What it implies |
|---|---|---|
| **Task member** | A `task_users` row exists for this user × task | The user is *eligible* to receive kits from this task and see them in their **Work** tab. |
| **Task admin** | `task_users.admin = true`<br>OR project admin of the task's project (transitively) | Can edit the task (rename, change status, change workflow, change kit_type), see all kits including others' done kits, download transcripts, and manage task members, including making them task admins. |
| **Upload task member** | Task member of the task the project owner has made the project's **upload task**, *and* a project member | Per-project S3 only (§2.6): may add files under the project's prefix in S3. Not a separate role — it's ordinary task membership, so it's granted the way any is, by a task admin (§2.4.6). A project with no upload task has no one who can write to it, its owners included. |
| **Download task member** | Task member of the task the project owner has made the project's **download task** | May use the download features for the project's work: the download task's own **Download transcripts** page (§2.3.2), the task's **Download Transcript** zip, the **Download** button on the Kits and Sources tables, and the editor's **⬇ Download transcript**. Like the upload task, it's ordinary task membership, granted by a task admin. **By default a project has no download task, and then only system admins can download** — not owners, project or task admins, portal managers or project managers. |

### Per-kit roles

There's no separate "kit role" — access to a kit is derived from the task it belongs to:

- A kit is **assigned** to a specific user (`kits.user_id`); only that user can edit it via the annotation tool. They keep that lock until they mark it Done, Broken, or Skip.
- Reading a kit — its transcript, annotation log and audio, including in **read-only** mode (`/workflows/<workflow_id>/read_only/<kit_uid>`) — is open to the user it's assigned to, to admins of its task (and so of its project, and portal managers), and to project managers. Nobody else, other task members included.
- Changing a kit's state, owner or assignment takes an admin of its task.
- With per-project S3 on (§2.6), a kit whose audio is an `s3://` source also needs you to be a **member of the kit's project** — that applies to every reader above, system admins included.

### Quick reference: "who can do what"

For a feature gated on a role, *anyone above it* can do it too. A feature this guide lists as needing a project manager needs a portal manager, for now.

```
   system admin
        │
   portal manager  (= project manager, for now)
        │
        │  owner of every project
        ▼
   project owner
        │
   project admin   ←── admin of every task in the project
        │
   task admin
        │
   task member
```

---

## 2. Functionality

### 2.1 Getting an account, signing in

The auth surface is small and entirely available to anyone (signed in or not), since the whole point is to *get* you signed in.

#### Getting an account (by invitation only)

There is no signup. A portal manager or administrator creates the account on
the **Invites** tab (*Invite someone*, §2.2.7) and sends the person a one-time
link, valid for 7 days — copied into an email of their own, or, on an instance
with outbound mail, emailed from the app as well. Opening it:

| What | Where | Notes |
|---|---|---|
| Open the invitation link | `/access/<user id>#<token>` | Activates the account, signs the person in, and takes them to **Choose a new password** without asking for an old one (*Password rules*, below). With two-step sign-in on, setting that up comes next. The link works once — but only a real visit spends it, so a link previewer or mail scanner fetching the URL can't use it up (§2.2.7, *Invites*). |

The sign-in page says accounts are by invitation, in place of a signup link.

#### Sign in / Sign out

| What | Where | Notes |
|---|---|---|
| Sign in | `/session/new` (form POSTs to `/session` → `sessions#create`) | Requires email + password. **Rate-limited** to 10 attempts per 3 minutes per IP — exceeding it triggers *"Try again later."* On success, redirects to the user's dashboard (`/users/<id>`). Account must be activated. **Lockout:** 3 wrong passwords in a row lock the account for 30 minutes, during which even the right password is refused; a successful sign-in resets the count. A locked account gets the same message as a wrong password or an unknown address (*"Try another email address or password. After 3 failed attempts in a row, an account is locked for 30 minutes."*), so the form never reveals which addresses have accounts or which are locked. Completing a password reset, or opening an access link from an administrator, unlocks it straight away. |
| Sign out | `DELETE /session` → `sessions#destroy` | Terminates the current session and redirects to `/session/new`. Available wherever the dashboard renders a sign-out control. |

#### Reset password (and optionally rename) ([signed-out, no role required])

| What | Where | Notes |
|---|---|---|
| Request a reset link | "Username/password recovery" link on `/session/new`, or `/passwords/new` directly (form POSTs to `/passwords` → `passwords#create`) | Sends `PasswordsMailer.reset` to the email address *if* one matches, but the page always shows the same notice (*"Password reset instructions sent (if user with that email address exists)."*) regardless — so an attacker can't enumerate users. |
| Set a new password | Click the reset link in the email → `/passwords/reset#<token>`. The token is in the fragment, which the browser never sends; the page's script removes it from the address bar and posts it (`passwords#claim`), the server holds it in the session, and the form PATCHes `/passwords/reset` (`passwords#reset`). So no request path, and no log, ever carries a live token. (`/passwords/<token>/edit`, the older form of the link, still works for links already sent.) Needs JavaScript. | The form lets you update **password + password confirmation** *and* the **username**. Token is single-signed and expires; an invalid/expired token redirects back to `/passwords/new` with *"Password reset link is invalid or has expired."* |

#### Password rules

Every password someone chooses — after an invitation, in a reset, on the Account tab, or
on the change form below — must:

- be at least **16 characters**;
- include an **uppercase letter, a lowercase letter, a number and a special
  character** (anything that isn't a letter or digit, a space included);
- not contain a **common word or pattern** — the list is
  `config/password_blocklist.txt`: frequent passwords, keyboard runs and
  repeats, months, days, seasons, and this application's own name and subject.
  Look-alike swaps don't help (`P@ssw0rd` still contains *password*). Ordinary
  words outside the list are fine, so a phrase of unrelated words with a few
  symbols works well;
- not contain the account's **username or email address**, or a part of either
  three characters or longer (`jane.doe@lab.org` rules out *jane*, *doe*,
  *janedoe* and *lab*). The app stores no date of birth, so that can't be
  checked;
- not be **one the account has used before** — every earlier one, unless
  `PASSWORD_HISTORY` limits it to the last N.

**Passwords expire** after 90 days (`PASSWORD_MAX_AGE_DAYS`). On the next
request after that, the user is sent to **Choose a new password**
(`/account/password/edit`) and can do nothing else until they have; requests
from the dashboard get a 403 saying so. The same happens to an account whose
password was never chosen by its user: one created by an access link or an
invite, or **any account from before these rules** — a stored password can't be
checked against them, so everyone chooses a new one at their first sign-in.

The change form asks for the current password, except straight after signing in
with an access link (§2.2.7): that link is how someone gets in without knowing
it, so it lets them choose one without, once. Passwords the app makes up itself
— for an account nobody has chosen one for yet — are exempt from the rules,
and never count as chosen.

#### Two-step sign-in (when `MFA_ENABLED`)

Off by default. When an instance turns it on, everyone signs in with a code from
an authenticator app (Google Authenticator, Microsoft Authenticator, 1Password,
Duo Mobile or any other TOTP app) as well as their password.

- **Setting it up.** A user without it is taken to **Set up two-step sign-in**
  (`/account/mfa`) at their next request and can do nothing else first: scan
  the QR code (or type the key), enter the code the app shows, then save the
  10 **recovery codes** shown — once only; only digests are kept.
- **Signing in.** After the password, a second page asks for the current code,
  or a recovery code, each of which works once. The page times out after 5
  minutes. A code is never accepted twice.
- **Wrong codes** count toward the sign-in lockout like wrong passwords (3 in a
  row lock the account for 30 minutes), and a right password in between
  doesn't reset the count.
- **Access links** stand in for the password, not the code: with two-step
  sign-in set up, the code is still asked for, and then the user chooses a
  password as usual.
- **New recovery codes:** the Account tab links to `/account/mfa`, which
  replaces them for a current code from the app (not a recovery code).
- **Lost phone and recovery codes:** an administrator runs
  `bin/rails mfa:reset EMAIL=address`, which clears the authenticator and signs
  the user out everywhere; they set it up again at their next sign-in. Check who
  is asking first — whoever signs in next with the password sets the new one.

#### Inactive accounts

An account nobody has signed in to or used for **180 days**
(`INACTIVE_ACCOUNT_DAYS`) is **disabled**: deactivated, and signed out on every
device. Use means signing in or making requests while signed in, and is
recorded at most once a day. A background job (`DisableInactiveAccountsJob`)
does this every night at 3am; signing in also checks, so the limit holds even
where no job runs. On deployment, existing accounts are dated from the latest
evidence of use: a session, an annotation they wrote, or when they were
activated or created.

Someone signing in to a disabled account, with the right password, is told
*"This account was disabled after 180 days without use. Ask an administrator to
re-enable it."* With a wrong password they get the usual answer, so the
message gives nothing away.

**Re-enabling.** Disabled accounts appear on the dashboard's **Activations**
tab (portal managers and admins), in the *Unactivated and disabled users* list,
marked *disabled for inactivity*; **Activate** re-enables the account and restarts the clock. An
access link does the same. To see who is past the limit, or disable them at
once: `bin/rails users:inactive` (add `DISABLE=1`).

#### Security log ([system admins])

Every event that matters to an account's security is recorded in an
append-only log — the app can add to it but not change or delete it — with the
time, the account it concerns, who did it when that's someone else (an
administrator granting a role, say), the IP address and browser, and a few
details. Passwords, codes and tokens are never recorded; a failed sign-in for an
address with no account records the address as typed, or *(not an address)* when
it isn't one, in case it was a password.

**Reading it:** `/security_events`, linked from the Account tab for system
admins. Filter by event, by user (name or email address, matching either the
account or the one who acted) and by date; newest first, 100 a page. **Download
CSV** exports the current filter, oldest first. Each event is also written to
the Rails log as one `[security] event=… user=… actor=… ip=… details=…` line,
for shipping to a central log system.

Recording happens in the models where it can — memberships, roles, admin and
activation changes, kit types, features and workflows — so every route is
covered, the dashboard, invites, task imports and a Rails console's `update`
alike; outside a request there's no actor or address. A console's
`update_column` skips it, which is why the `users:` tasks exist. A session
ending by timeout is recorded when its cookie next turns up, and by a sweep
every 10 minutes (`ExpireIdleSessionsJob`) for the ones that never do; a
sign-out by the screen lock is a `sign_out` with `reason: screen_lock`.

The log keeps everything; nothing prunes it.

| Event | Meaning |
|---|---|
| `sign_in.success` | Signed in |
| `sign_in.failure` | Wrong password, or an unknown address |
| `sign_in.locked_out` | Sign-in refused: the account is locked |
| `sign_in.not_activated` | Right password on an account not yet activated |
| `sign_in.disabled` | Right password on an account disabled for inactivity |
| `sign_out` | Signed out |
| `account.locked` | Locked after too many failed sign-ins |
| `account.created` | Signed up |
| `account.activated` | Activated (by an administrator, or by opening an invitation link) |
| `account.disabled_inactive` | Disabled after the inactivity limit |
| `account.deactivated` | Deactivated by hand (dashboard, users:deactivate, or the console) |
| `admin.granted` | Made a system admin |
| `admin.revoked` | No longer a system admin |
| `session.expired` | A session ended after the idle limit (found on its next use, or by the sweep every 10 minutes) |
| `project_member.added` | Added to a project |
| `project_member.removed` | Removed from a project |
| `task_member.added` | Added to a task |
| `task_member.removed` | Removed from a task |
| `kit_type.changed` | A kit type was created, changed or deleted |
| `feature.changed` | A feature was created, changed or deleted |
| `workflow.changed` | A workflow was created, changed or deleted |
| `password.changed` | Changed their password |
| `password.change_failed` | Password change refused: wrong current password |
| `password.reset_requested` | Asked for a password reset email |
| `password.reset` | Set a new password through a reset link |
| `mfa.success` | Passed two-step sign-in |
| `mfa.failure` | Wrong two-step code |
| `mfa.recovery_code_used` | Signed in with a recovery code |
| `mfa.enrolled` | Set up two-step sign-in |
| `mfa.recovery_codes_renewed` | Made new recovery codes |
| `mfa.reset` | Two-step sign-in cleared by an administrator |
| `access_link.created` | An access link was made for the account |
| `access_link.revoked` | An access link was revoked before it was used |
| `access_link.used` | Signed in with an access link |
| `invite.sent` | Invited |
| `group.added` | Added to a group (Portal Managers and Project Managers grant roles) |
| `group.removed` | Removed from a group |
| `project_role.changed` | Project owner or admin flag changed |
| `task_role.changed` | Task admin flag changed |
| `download_task.changed` | A project's download task was set or cleared (its members may download) |
| `access.refused` | Asked for something they may not see or do: what, and what they were told. The same request again within 10 minutes isn't repeated. Opening one of the dashboard's tabs that is for administrators counts, so a few of these are ordinary; many different ones aren't |
| `kit.viewed` | Read a kit that isn't their own |
| `transcripts.read` | Read all of a task's finished transcripts at once, to download them or to compare them on screen |
| `file.downloaded` | Downloaded a transcript from the editor, or a table from the dashboard. The page reports these, having made the file itself |
| `file.upload_link` | Was given a link to upload a file to a project, and where it goes |

#### View own profile / dashboard ([signed-in user only])

| What | Where | Notes |
|---|---|---|
| Open dashboard | `/users/<your-own-id>` (`users#show`, `correct_user` filter) | The only profile page in the app, and the only place to start working on tasks. Even a system admin gets *"you can't access other users' profiles"* if they try `/users/<other-id>` — the gate only allows the user themselves. |

#### Things you can't do through the UI

These exist as concepts in the data model but no UI exposes them:

- **Change your email address** — there's no `users#edit` / `users#update`. The address you signed up with is permanent; reset flow doesn't change it either.
- **Delete your own account** — no `users#destroy` either.
- **Promote yourself or anyone else to system admin** — from a shell on the server, `bin/rails users:grant_admin EMAIL=…` / `users:revoke_admin EMAIL=…`, both in the security log.
- **Become a portal manager** (and so, for now, a project manager — §1) — that comes from joining the `Portal Managers` Group, which only an existing portal-manager-or-higher can do (via the **Groups** dashboard tab — see the next section).

### 2.2 Dashboard top-level tabs

The dashboard at `/users/<your-id>` is a single page with ten top-level tabs along the top, plus **Activations** for portal managers. Every other tab is *visible* to every signed-in user — what changes is what's *populated* and what *actions* you can take inside.

**Activations** (portal managers and admins) has two lists. *Unactivated and
disabled users* — accounts awaiting activation, and those deactivated or disabled
for inactivity — each with **Activate**. *Active users* — search by name or email
address (up to 50 shown), each with **Deactivate**, which asks once more
(**Confirm deactivate**) and then signs the account out everywhere and stops it
signing in, moving it to the first list. Only an admin can deactivate an admin,
and nobody can deactivate their own account. Both actions are in the security
log. From a shell, `bin/rails users:deactivate EMAIL=…` does the same.

The "Set yourself to …" buttons under the **Permissions** tab only ever *downgrade* what the front-end thinks your role is for the rest of that browser session — they never write to the server. So they're useful for previewing what the dashboard looks like to a less-privileged user, but you can't grant yourself any role this way.

#### 2.2.1 Work

The default landing tab (renamed to "Work" in the trigger; the value is `tasks` internally).

| What | Role required |
|---|---|
| See your task list — every task you're a member of (a `task_users` row exists), with columns Project / Task / Action / Status / Done Kits | Signed-in user. Rows show only the tasks the *viewing* user is a member of, regardless of their other roles. |
| Click a row's **Action** link to start (or continue) work on a task | Signed-in user, must already be a task member of that row's task. The link is `/workflows/<task_user_id>/work/<workflow_id>` and lands you in the annotation tool. |

There's no Create button on this tab — task membership is granted from the **Project Tasks** sub-tab (see §2.3) by a project admin.

#### 2.2.2 Projects

| What | Role required |
|---|---|
| See the projects table | Signed-in user. **Project manager** sees *all* projects; everyone else sees only the projects they're a member of (`project_users.user_id` matches). The label above the table flips between "All Projects" and "My Projects" accordingly. |
| Open a project (drills into Project Info / Project Tasks / Project Members sub-tabs — see §2.3) | Signed-in member of that project. |
| **Create Project** | Project manager. The trigger renders only if `lead_annotator` (= project manager) is true. |
| **Delete Project** (after selecting one) | System admin. The Delete trigger only appears when `admin` is true. |

#### 2.2.3 Kit Types

A Kit Type is the template that defines a Task's annotation tool, available constraints, and which `NodeClass` is its tree root.

| What | Role required |
|---|---|
| See the Kit Types table (ID + Name) | Project manager. |
| Open a Kit Type (drills into Info / Members sub-tabs) | Project manager. |
| Edit a Kit Type's name, description, JavaScript template, root NodeClass, etc. | Project manager who administers every task using the type, or portal manager. A kit type belongs to no project, so one can sit under several projects' tasks; the patch endpoint refuses a type used by any task you don't administer, whether as the task's type or through its kits. |
| **Create Kit Type** | Project manager. Trigger gated on `lead_annotator`. |
| **Delete Kit Type** (after selecting one) | System admin in the interface (gated on `admin`). The endpoint applies the same rule as editing. |

#### 2.2.4 Features

A Feature is a named option (with a category, value, label, description) that can be attached to other entities — currently used for task-level toggles.

Who can do what:

| What | Role required |
|---|---|
| See the Features table | System admin. |
| Open / view a Feature | System admin. |
| Edit a Feature | System admin. |
| **Create Feature** | System admin. |
| **Delete Feature** | System admin. |

(The features themselves still apply to everyone: a task's Info panel lists the `task` features for its admins to set, and a kit type's those of category `kit_type`.)

#### 2.2.5 Workflows

A Workflow is the kit-assignment strategy a Task uses:

- **`Orderly`** — kits already exist (made on the **Kits** tab); the workflow hands out the oldest unassigned one.
- **`OnTheFly`** — a new kit is created from the task's own `docid` every time, so the same audio is worked over and over.
- **`SameListForEveryone`** — the task carries a list of documents (the **Docid List** tab, §2.4.7) and every user of the task works that same list.

Who can do what:

| What | Role required |
|---|---|
| See the Workflows table | Project manager. |
| Open / view a Workflow | Project manager. |
| Edit a Workflow | System admin. |
| **Create Workflow** | System admin. |
| **Delete Workflow** | System admin. |

#### 2.2.6 Groups

Groups are arbitrary collections of users. One has special meaning: `Portal Managers` — membership grants that system-level role. A `Project Managers` group grants nothing extra while project manager is the same role as portal manager (§1).

| What | Role required |
|---|---|
| See the Groups table | System admin. |
| Open a Group (drills into Group Info / Group Members sub-tabs) | System admin. |
| Edit a Group's metadata (name, description, type) | System admin. |
| Add a user to a Group / remove a user | System admin. There's no "group admin" role and no per-member admin flag. Adding someone to `Portal Managers` is the canonical way to grant that system-level role, so granting it takes an admin. |
| **Create Group** | System admin. |
| **Delete Group** | System admin. |

#### 2.2.7 Invites

There is no public sign-up: every account starts with an invitation from a
portal manager or system admin (*Accounts: by invitation only*,
[CONFIGURATION.md](CONFIGURATION.md)).

##### Invite someone

At the top of the tab, for **portal managers and system admins** only. Creates
the account and hands you a URL to send them yourself — email, chat, phone, paper.

| What | Detail |
|---|---|
| **Create Link** (name + email) | Creates an inactive account with a random password nobody needs to know, and returns the invitation link. `POST /access_links`, gated on `portal_manager?` (which includes admins). |
| *Email the link to them too* | Shown only when outbound mail is on (`MAIL_ENABLED`), and ticked by default. The app sends the link itself, naming you as the inviter, and the page says whether it went. Without mail, or if it couldn't be sent, copy the link and send it from your own email. |
| The link | `/access/<user id>#<token>`. Opening it activates the account, starts a session, and takes the person straight to **Choose a new password**, without asking for the old one (*Password rules*, §2.1). If two-step sign-in is on, setting it up follows. |
| Why the token is after a `#` | A fragment is never sent to the server, and the page it opens does nothing on its own: its script posts the token to finish the job. So anything that merely *fetches* the URL — a chat previewer, a URL-defence proxy, a mail scanner — spends nothing, and the person you sent it to still gets in. Links made before 2026-12-18 have the token in the path and still work. |
| **Single use** | The click clears the stored digest, so the same URL won't work twice. A refresh, a second click, or a later sign-out all mean the user needs a new link. |
| **Expiry** | A link not used within 7 days stops working; create another. |
| Re-issuing | Creating a link for an address that already exists doesn't make a second account — it issues a fresh link for that user and keeps their name. This is also the recovery path for someone who has lost their password on an instance without mail. |
| **Who for** | A portal manager can create links for anyone except admins and other portal managers; only an admin can create those. A link signs its holder in as that user, so it would otherwise make a portal manager an admin. |
| **Invitation links** table | Name / Email / Created / By / Link / Account, for **every** account a link was ever made for — a record, not a to-do list. **Link** is *Waiting* (made, unused, still inside its seven days), *Ran out* (unused and past them), *Revoked* (cut off before anyone used it) or *Used*. **Account** is whether that person can sign in yet. Rows stay after a link is used; the table said "not used yet" and dropped the row the moment the link worked, which read as the invitation never having been recorded. |
| Selecting a row | Offers **Replace link** / **New link** for that person, and **Revoke** while a link is waiting. The link itself is shown once and never again — only its digest is kept — so making another is how you get a working one. A new link stops the old one working, and clears any earlier revocation, so the row describes the new link rather than the old one. |
| **Revoke** | Stops a waiting link working without issuing another. The account stays — removing someone is the Users tab's job. `DELETE /access_links/:id`, under the same rule as creating: a portal manager may not revoke an admin's or another portal manager's link, since cutting an administrator off is the other half of being able to act as one. |
| Revoked or used? | Both leave the digest empty, so the list would have to call them the same thing. `access_revoked_at` is recorded to tell them apart, which is the only reason that column exists. |
| Nothing there yet | The table says so. It used to render nothing at all, so an empty list and a list that had failed to load looked the same. |

Only the token's digest is stored, so the URL is shown exactly once, when you create
it — there's no way to look it up afterwards. If you lose it, create another.

Treat a live link like a password: anyone holding it becomes that user on first
click. Send it only to the address you created it for. On an instance with
outbound mail, a user who forgets their password can use the ordinary
password-reset flow (§2.1); without mail, a new link is the only recovery path.

The audit log records each link as `access_link.created` (with `emailed` when the
app sent it), the new account as `account.created`, its use as
`access_link.used`, and a link cut off before use as `access_link.revoked`,
with who did it. A row in the table describes the **latest** link only, since
making another overwrites the digest and both timestamps — the log is where the
history of a particular link is.

#### 2.2.8 Permissions

A read-only display of your current system-level role plus "preview as a lower role" buttons.

| What | Role required |
|---|---|
| See your current role label (*"You're an Admin."* / *"… a Portal Manager."* / *"… a Project Manager."* / *"You don't have any global permissions."*) | Signed-in user. |
| Click **"Set yourself to <lower role>"** | Signed-in user. **Important:** this only mutates the in-memory Svelte state for the current browser session. It does *not* change `users.admin` or your group memberships. Refreshing the page restores your real role. The button is there so admins can sanity-check what less-privileged users see. There's no upgrade direction. |

#### 2.2.9 Account

Your own settings. Visible to every signed-in user.

| What | Detail |
|---|---|
| **Change password** (current password, new password, confirmation) | Requires your existing password, so a borrowed browser can't quietly change it. The new one must follow the *Password rules* (§2.1) and match its confirmation. `PATCH /account/password`, which requires authentication and is rate-limited to 10 attempts per 3 minutes. |
| Other devices | A successful change destroys every other session for your account and tells you how many — the current browser stays signed in. That's how you evict a device you no longer control, or retire a spent access link. |
| Idle sign-out and screen lock | After **30 minutes** with no keyboard, mouse or touch input (`SESSION_IDLE_MINUTES`), the page signs out and replaces itself with the sign-in page — *"You were signed out after 30 minutes without activity"* — so nothing of your work stays on screen, and **Back** doesn't bring it back (signed-in pages aren't cached). Input in any of this site's tabs counts for all of them. A line left typed in the editor is saved before the page clears. The server ends any session unused for the same 30 minutes, so a copied cookie stops working too; requests count as use there, so someone working is never cut off. |

Forgotten passwords are a different path: with outbound mail, use the reset
flow (§2.1); without it, ask an administrator for an access link (§2.2.7).

### 2.3 Project drill-in

To get here: **Projects** tab → click a project row → **Open** (boiler3) — *or* the equivalent **Open Project Info** / **Open Task List** buttons. The drill-in adds a second row of tabs for that one project: **Project Info** / **Project Tasks** / **Project Members**.

To even reach the drill-in you must be a **project member** (a `project_users` row exists). Project managers see all projects in the table and can drill into any of them; non-managers only see projects they're a member of, so the drill-in is implicitly gated by membership for them.

#### 2.3.1 Project Info

| What | Role required |
|---|---|
| See ID and name | Project member. |
| **Rename** the project (inline-editable Name field) | **Project owner.** The Patch input only renders when the server response says `project_owner_bool: true`; non-owners see a read-only "Name: …". The PATCH `/projects/<id>` endpoint also enforces this server-side via `project_owner_user`. |

There's no other field on Project Info — projects only have ID and name in the schema. Most of the metadata that varies *per project* lives on its tasks.

#### 2.3.2 Project Tasks

| What | Role required |
|---|---|
| See the task table (ID / Task / Available Kits / Source UID, plus **Upload** with per-project S3 on) | Project member. The header reads **"All Tasks"** for project admins and **"My Tasks"** for non-admins, but in both cases the rows are *all* tasks on the project — the label is just a UI hint, not a filter. |
| Open a task (drills into Task Info / Kits / Done Kits / etc. — see §2.4) | Project member. The contents of those task sub-tabs *are* gated further (e.g. Kits requires task admin) — see §2.4. |
| **Create Task** (dialog: name, then defaults) | **Project admin.** Trigger gated on `project_admin_bool`. New tasks default to workflow=`OnTheFly` and a fresh per-task `KitType` (with `web_audio` + `show_source` constraints) if those aren't specified. The POST `/projects/<id>/tasks` enforces `project_admin?`. |
| **Delete Task** (after selecting one) | **Project admin.** Trigger gated on `project_admin_bool`. The DELETE `/projects/<id>/tasks/<task_id>` endpoint enforces `project_admin?`. |
| **Make Upload Task** (after selecting a task) | **Project owner** (so also portal managers), and only on an instance with per-project S3 turned on (§2.6). Makes the selected task the project's upload task: its members may then add files to the project's S3 prefix. It also gives the task the **File Upload** kit type and the OnTheFly workflow, unless it already holds transcription work (*Upload and download tasks*, below). The **Upload** column shows `yes` against the current one, and the button doesn't appear while that task is selected. A project has at most one upload task; choosing another moves it. PATCH `/projects/<id>` with `s3_upload_task_id`, which only accepts a task in that project. Deleting the upload task leaves the project with none. |
| **Make Download Task** / **Remove Download Task** (after selecting a task) | **Project owner** (so also portal managers). Makes the selected task the project's download task — its members may then download the project's work (see *Download task member*, §1) — or, on the current one, removes it, leaving downloads to system admins. Making it also gives the task the **File Download** kit type and the OnTheFly workflow, unless it already holds transcription work; removing it changes nothing about the task. The **Download** column shows `yes` against the current one. PATCH `/projects/<id>` with `download_task_id`, which only accepts a task in that project; every change is in the security log (`download_task.changed`). Deleting the task leaves the project with none. |

The "Open" + "Open Task Info" / "Open Kit List" buttons under the table appear once a row is selected (boiler7 on the task model). "Open Task List" is the same as the parent action; it's there for symmetry.

##### Upload and download tasks

The upload task and the download task decide *who* may upload or download; giving
those tasks the **File Upload** or **File Download** kit type gives their members a
page to do it on. **Make Upload Task** and **Make Download Task** do both: besides
choosing who may, they give the task the **File Upload** or **File Download** kit type
and the **OnTheFly** workflow. So setting one up is:

1. **Create Task** on the project (say *Uploads*, or *Downloads*), and select it.
2. Click **Make Upload Task** or **Make Download Task**.
3. Add the people who should upload or download as members of the task (§2.4.6).
   They must be project members too.

The buttons leave the kit type alone on a task that already holds transcription work,
so an annotation task can be the download task and keep opening in the transcription
tool; a message says so, and its members then download from the dashboard and the
editor as before. Setting the kit type by hand (on **Task Info**) works too.

A member opens it from their **Work** tab like any task. Instead of the transcription
tool they get:

| Page | What it does |
|---|---|
| **Upload files** | Choose a folder (optional) and one or more files — audio, transcripts or JSON, up to 5 GB each; each is put in the project's area of the S3 bucket at `<project id>/<folder>/<file name>`, replacing a file of the same name. The table shows the `s3://<folder>/<file name>` source a kit in the project uses to read it. Needs per-project S3 (§2.6); without it, or for someone who isn't in the project's upload task, the page says why instead. |
| **Download transcripts** | Choose one of the project's transcription tasks and what to include (headers, speaker, section), and get a zip of one TSV per finished kit — the same files as the task's **Download Transcript**. Only for members of the project's download task (and system admins); anyone else is told so. |

**The record.** Each person's first visit makes them a kit (that's what OnTheFly does),
and every upload or download they make is recorded in it, failed ones included: for
an upload the file name, where it went, its size, whether it replaced a file, when,
and the result; for a download the task, how many transcripts, the options, the zip's
name, when, and the result. The page lists what the kit holds. These records are in
their own namespaces (`FileUpload`, `FileDownload`), so they never show up as
transcript text. There's nothing to finish: one kit can hold any number of uploads or
downloads, and marking it done (from the Kits tab) just means their next visit starts
a new one. A task admin can read a member's record by opening their kit read-only.

The kit types are created by a migration (and by `db/seeds.rb` on a new database), so
an instance has them once it has been deployed with this version.

#### 2.3.3 Project Members

A two-pane layout: the members table on the left, an editor pane on the right.

| What | Role required |
|---|---|
| See the members table (User ID / Name / Owner / Admin) | Project member. Server returns the full member list to anyone who's a member. |
| **Add Member** dialog (autocomplete of users not already in the project, click to invite) | **Project admin.** The Add trigger renders only when `project_admin_bool` is true. POST `/project_users` enforces `project_admin?` server-side. |
| **Remove Member** dialog (after selecting a member) | **Project admin.** Trigger gated on `project_admin_bool` AND a selected user. DELETE `/project_users/<id>` enforces `project_admin?`. |
| Toggle the **Owner** checkbox on a selected member | **Project owner.** The right-pane editor only renders when `project_owner_bool` is true. PATCH `/project_users/<id>` enforces `project_owner?` for *both* fields below. |
| Toggle the **Admin** checkbox on a selected member | **Project owner.** Same gate as Owner above. |

Practical implication: a project admin who *isn't* an owner can add or remove members, but they can't promote anyone to admin/owner — that takes the project owner. (Or any portal manager / system admin, who get project owner transitively.)

### 2.4 Task drill-in

To get here: **Project Tasks** sub-tab → click a task row → **Open Task Info**. The drill-in adds a third row of tabs for that one task: **Task Info** / **Kits** / **Done Kits** / **Sources** / **Duals** / **Task Members** / **Docid List** / **Batches** / **Nodes** / **New Batches**.

To even reach the drill-in you must be a project member of the task's project (since you got here through the project drill-in).

#### 2.4.1 Task Info

| What | Role required |
|---|---|
| See ID and Name | Project member. |
| **Edit** the full set of task settings: Name (rename), **Status** (active/inactive), **Workflow** (dropdown of all workflows), **KitType** (dropdown of all kit types), **DataSet** (dropdown), plus a per-feature row for every `Feature` row of category `task` — e.g. `docid`, `1p_task_id`, `dual_percentage`, `dual_minimum_duration`, plus arbitrary checkbox-style features | **Project admin.** Boiler5 only renders the editable form when `project_admin_bool` is true; non-admins see only the read-only "ID: …" and "Name: …" pair. The PATCH `/projects/<pid>/tasks/<tid>` enforces `task_admin?` (which includes project admins transitively). |

#### 2.4.2 Kits

A two-mode tab: a kits table on its own, then a per-kit detail panel once you select a row.

| What | Role required |
|---|---|
| See the kits table (ID / UID / State / Source / Continue link / User / Broken Comment / Updated At) | Project member of the task's project. The header label says "All Kits" for task admins and "My Kits" for everyone else, but the rows are the same set. (`/kits/task/<tid>` returns all kits.) |
| Filter the table by **State** or **User** (filter pills) | Anyone who can see the table. Filters are client-side. |
| Click a row → **Open** the kit's detail panel (shows ID, UID, **User** dropdown to reassign) | Project member can see; **task admin** to actually change the User assignment via the User dropdown. The Patch on the dropdown calls PATCH `/kits/<id>/update`, which enforces `task_admin?`. |
| **Create Kits (Text Input)** dialog — paste docids, parse, create | **Task admin**, enforced by `/create_kits_from_kits_tab` as well as by the trigger only rendering when `vv.task_admin_bool`. See below for what a line may say. |
| **Create Kits (File Input)** dialog — upload a file of the same lines, parse, create | Task admin, same endpoint and the same line format as above. A file starting with `[` or `{` is read as JSON kit objects instead. |
| **Bulk Reassign** dialog — change user/state on every filter-matched row | Task admin. |
| **Download Transcript** dialog — generate a zip of TSV transcripts (one per kit) for the whole task | System admins, and members of the project's download task. Gated on `vv.may_download` (`Project#may_download?`). The data comes from `/kits/all?task_id=…`, which download task members, task admins and project managers can read, because the Sources comparison shows the same transcripts on screen; only the download is restricted. |
| **Download** the kits table (TSV or CSV, the rows as filtered) | System admins, and members of the project's download task (§1). Gated on `vv.may_download`; hidden from everyone else. |

##### Opening a downloaded transcript in a spreadsheet

The TSV files are written exactly as the annotators typed them, because the tool
reads the same format back in. Text that begins with `=`, `+`, `-` or `@` is
therefore left as it is, and Excel, Numbers and Google Sheets treat such a cell
as a **formula** when the file is opened directly. A segment typed as
`=HYPERLINK("https://…"&A2,"…")` becomes a live link that can send the
neighbouring cells, other transcript text, to whoever wrote it.

So **import** a transcript rather than opening it. In Excel use *Data → From
Text/CSV* and set every column to *Text*; in Google Sheets use *File → Import*
and turn off *Convert text to numbers, dates, and formulas*. The only change the
export makes to the text is to turn a tab or line break inside a segment into a
space, since either would otherwise shift that row's columns. This applies to
the in-tool ⬇ download (§2.5) too.

##### Creating kits from a list

One kit per line. The line starts with the docid — whatever this task's kits use as their source, an `s3://` url, a path or a bare name — and may then say who the kit is for:

```
s3://my-bucket/recordings/REC_one.wav
s3://my-bucket/recordings/REC_two.wav user_id=alice
s3://my-bucket/recordings/REC_three.wav user_id=alice@example.org
```

With per-project S3 on (§2.6), the part after `s3://` is a path inside this task's project rather than a bucket — `s3://my-bucket/recordings/REC_one.wav` is looked for at `recordings/` under a folder called `my-bucket` in the project's area. Leave the bucket name out of docids written for such an instance.

`user_id` accepts a user's id, name or email address, whichever you have to hand. A kit made with one belongs to that person: the workflow gives it to them and to nobody else. A line without one makes an ordinary unassigned kit, which goes to whoever asks for work next.

The **File Input** dialog reads a file of exactly these lines — upload it, then **parse as text**. A file whose first non-blank character is `[` or `{` is read as JSON kit objects instead.

**Parse as text** shows what each line was read as before anything is created. A line that can't be read — a field that isn't `user_id`, a word with no `=`, a `user_id=` with nothing after it — is reported there and blocks the Create button, so a typo doesn't quietly make fewer kits than you asked for.

A line naming a user who doesn't exist makes **no kit at all**, and is reported back after creating: a kit owned by nobody is indistinguishable from an ordinary unassigned one and would go to the wrong person. What was created, and what wasn't, appears above the kits table.

#### 2.4.3 Done Kits

| What | Role required |
|---|---|
| See the done-kits table (ID / UID / Source / User / Done Comment) | Project member. Header reads "All Done Kits" for task admins, "My Done Kits" otherwise; rows are server-filtered to `state == 'done'` but otherwise the same set. |
| Click a UID to open the kit in **read-only** mode (`/workflows/<workflow_id>/read_only/<kit_uid>`) | Project member, for their own kits; task admin or project manager for anyone's. The read-only viewer (`task_users#read_only`) and the `/kits/*` endpoints it loads from check this themselves. |

There's no Done-Kit-specific create/delete; this tab is read-only.

#### 2.4.4 Sources

The same kit list as the Kits tab, rolled up **per source** instead of per kit —
"who has finished this piece of audio, and how many people".

| Column | Meaning |
|---|---|
| **Source** | A unique `source_uid` among the task's kits (`none` for kits without one). |
| **Users Done** | How many *distinct* users have at least one kit for that source in the `done` state. A user with several done kits on the same source counts once. |
| **Who** | Those users, by name, alphabetically. Empty when nobody has finished it. |
| **Done Kits** | Done kits for that source (can exceed **Users Done** — the same user may have several). |
| **Kits** | All kits for that source in this task, in any state. |

Every source in the task gets a row, including ones nobody has finished yet
(**Users Done** 0). The table sorts by clicking a column header, filters with the
search box, and its download button exports the rows as TSV — for system admins and
members of the project's download task only, like every download (§1).

Same access as Kits / Done Kits: any project member, reading `/kits/task/<id>` and
aggregating client-side (`app/javascript/components/kit_sources.js`). Unassigned
done kits — where the server reports the user as the string `none` — are counted in
**Done Kits** but contribute no user.

##### Comparing annotators on one source

Click a source row and the table is replaced by a read-only comparison of every
**done** annotation of that source — no waveform, no editing. **Return to source
list** goes back.

It reads like a transcript: **one line per segment**, showing that segment's own
times, the annotator who wrote it, and the text. No line ever mixes two
annotators.

Lines are grouped into **blocks** separated by a rule. A block is a stretch of
audio: all the annotators' segments go on one timeline, and those that overlap —
directly or through a chain of overlaps — land in the same block, so versions of
the same audio read together even when annotators segment differently. Within a
block, lines run in time order. Segments that merely touch at an endpoint start a
new block, matching the reference-caption rule in the editor.

```
Time          Annotator   Text
─────────────────────────────────────────────
0.50–4.60     alice       that's carrie fisher
0.52–4.58     bob         That's Carrie Fisher
─────────────────────────────────────────────
4.80–6.60     alice       as princess leia          ← block highlighted:
4.79–5.30     bob         as Princess                 they disagree
5.30–6.61     bob         Leah
```

Blocks where the annotators disagree are highlighted, with the count above the
table. Disagreement is judged per annotator over everything they said in the
block, so one person splitting a sentence in two isn't a disagreement with
someone who kept it whole. Case, punctuation, and runs of whitespace are ignored,
so *"That's Carrie!"* and *"thats carrie"* agree. A block only one annotator
covered is a gap, not a disagreement.

Only done kits appear, since the transcripts come from `/kits/all` (the same
endpoint the Download Transcript dialog uses), which filters to `state = 'done'`.
An annotator whose done kit has no segments contributes no lines but still counts
in the annotator total. The alignment itself is
`app/javascript/components/source_comparison.js`.

#### 2.4.5 Duals

Currently inactive — renders the literal text `duals`. The component is commented out.

#### 2.4.6 Task Members

A two-pane layout (members table on the left, per-member editor on the right) — same shape as Project Members.

| What | Role required |
|---|---|
| See the members table (User ID / Name / State / Admin) | Project member. |
| **Add Member** dialog (autocomplete of users not already on the task) | **Task admin.** Trigger gated on `task_admin_bool`. POST `/task_users` enforces `task_admin?`. |
| **Add Members from Task** dialog (choose another task; every one of its members is added to this one) | **Task admin of both tasks.** Trigger gated on `task_admin_bool`. POST `/task_users/copy_from_task` enforces `task_admin?` on the destination *and* checks you administer the source, so another task's member list isn't readable to anyone who merely admins some task. |
| **Remove Member** dialog (after selecting a member) | **Task admin.** DELETE `/task_users/<id>` enforces `task_admin?`. |
| Toggle the **Admin** checkbox on a selected member | **Task admin.** The right-pane editor renders when `task_admin_bool` is true. PATCH `/task_users/<id>` enforces `task_admin?`. |
| Change the member's **State** (`needs_kit` / `has_kit` / `hold` / `paused`, plus `null`) | Task admin. Same PATCH endpoint and gate. |

Unlike projects (where promoting to admin/owner needs the owner), promoting another task member to task admin only needs *task admin*. Practical effect: any task admin can hand the keys to anyone else.

##### Adding everyone from another task

Setting up a second task for the same group of annotators is the common case, and adding them one at a time is the slow way. **Add Members from Task** lists every task you administer — the ones you're a task admin of, plus every task in a project you admin or own — with its project and how many members it has, and adds all of them to the task you're looking at.

What it copies is *membership*, and only that:

- Someone who is an **admin** of the other task is added here as an ordinary member. Admin is granted per task, and copying it would hand out rights nobody asked for.
- Their **state** starts fresh (`null`), the same as anyone added by hand — so the workflow gives them their first kit rather than carrying over where they'd got to elsewhere.
- Anyone **already a member** is left exactly as they are. Nothing is overwritten and it isn't an error, so you can run the same copy again after the other task gains people.

The dialog reports what happened — who was added, and who was already there — and stays open so you can read it. The members table behind it refreshes when you close the dialog.

The task you're looking at isn't on its own list, and a task you don't administer isn't either.

#### 2.4.7 Docid List

The list of documents this task hands to **every** one of its users. One docid per line — whatever this task's kits use as their source (an `s3://` URL, a path, a bare id).

| What | Role required |
|---|---|
| See the list | **Task admin.** Non-admins get *Permission Denied* in the tab; GET `/task_docids` returns it. |
| Edit and **Save list** | **Task admin.** POST `/task_docids` enforces `task_admin?`. |

Saving replaces the whole list. Blank lines, stray whitespace and repeats are dropped, and the box redraws with the list as stored — so what you see afterwards is what was kept, not what you typed.

The list only does anything when the task's **Workflow** is `SameListForEveryone` (set on **Task Info**). Under any other workflow it's ignored, and the tab says so rather than hiding — a list is usually entered before the workflow is switched over.

Under that workflow, when a user comes for work and has no kit waiting, a kit is created for each document on this list they haven't had yet, and they're given the first of them. So:

- Every user of the task works the same documents, each in their own kits.
- A user part-way through the list just gets their next kit; nothing new is created.
- A user who has finished the list stays finished — it's a list, not a supply of work. Their **Work** tab then reads *No Available Kits* for that task.
- Before a user starts, the task has no kits at all: they're made when the user arrives. The **Work** tab still offers **Start Now**, because what's left is judged by the list rather than by counting kits that don't exist yet.
- The **Available Kits** column on the Project Tasks table counts the same way — every document each member is still owed, plus any kits already waiting. A task with a list of 10 and 4 members reads 40 before anyone starts.
- A document **added** to the list later reaches everyone, including people who had already finished.
- A document **removed** from the list is not handed out again, and kits already made from it are left alone.

#### 2.4.8 Batches / Nodes / New Batches

All three are currently inactive — they render the literal text `batches` / `nodes` / `nb`. The components are commented out (Batches / Nodes / NewBatches), but the placeholder source notes that when they're re-enabled they'll require `project_admin || lead_annotator || task_admin`.

### 2.5 Annotation tool

You enter the annotation tool by clicking the **Action** link on a row in the **Work** tab — that lands you at `/workflows/<task_user_id>/work/<workflow_id>` (`task_users#get`). The server runs the task's workflow's `work` method, assigns or auto-creates a kit if needed, and renders the work page.

To even reach the page you must be a **task member of the kit's task** (a `task_users` row exists), and the assigned kit's `user_id` must equal yours — which is what the workflow set up. Trying the URL with someone else's `task_user_id` redirects to the dashboard with *"wrong user"* (or, if you're a system admin, drops you into read-only mode for that kit).

#### 2.5.1 Page layout

Top to bottom:

| Region | What's there |
|---|---|
| **Header strip** | Source filename · selection start/end · muted indicator · playback-speed buttons (0.5×, 0.8×, 1×, 1.5×, 2×, 3×) · upload (⬆) · download (⬇) · close-kit (✓) · keyboard-help icon · home (House icon) link |
| **Waveform** | Canvas-rendered audio. Click to set cursor; drag to set selection. The page on first load downloads the audio for your kit's `source_uid`. |
| **Segments table** | One row per `SegmentListItem` in the tree. Sorted by `beg` time. Columns: speaker · begin · end · text (editable when active) · section. Click a row to make it the active segment. |
| **Hidden help screen / input modal / settings dialog** | Reveal by keystroke; covered below. |

#### 2.5.2 What you can do (gated by kit-type constraints)

These four header buttons are individually feature-flagged on the **kit type's** constraints (set on the **Kit Types** tab, §2.2.3, by a project manager who administers every task using that kit type, or a portal manager; the checkboxes there come from the `Feature` rows of category `kit_type`).

| Button | Always visible? | Gate |
|---|---|---|
| **⬆ Upload transcript** | Only if visible | `constraint_import_transcript` is set on the kit type, **or** the viewer is a project manager. Opens the upload-transcript dialog (paste TSV / load from file / auto-import via service). |
| **⬇ Download transcript** | Only if visible | The viewer is a system admin or a member of the project's download task (`may_download` in the page data, from `Project#may_download?`). The kit type's `export_transcript` and `export_transcript_to_task_admin` flags no longer grant it. Opens the in-tool download dialog (filename + Include Headers / Speaker / Section checkboxes → Create Preview → Download File). Import the file into a spreadsheet as text rather than opening it — see *Opening a downloaded transcript in a spreadsheet* (§2.4). |
| **✓ Close kit** | Always visible | No role gate beyond being the kit's assignee. The dialog flavour depends on `constraint_audit`: with audit, a popover with "Done comment Yes/No/Maybe" radios; without audit, a modal with "✓ Done", optional comment textarea, and "Skip / Broken" radios. |
| **💬 Comments** | Only if visible | The kit type has the `comments` constraint set. Shows or hides the comments panel under the transcript — see §2.5.6. |
| **Keyboard / Home** | Always | Help & navigation. |

#### 2.5.3 Modes and the keyboard

The waveform has three keyboard modes. The active mode determines what each key does. Press **Esc** or **/** in any mode to open the mode picker. Most users live in **cursor** mode.

**Cursor mode** (default):

| Key | Action |
|---|---|
| `Space` | Play current span / stop |
| `Enter` | Add a new transcript line for the current selection (creates a SegmentListItem with Arc + Text) |
| `,` | Split the active segment at the cursor |
| `m` | Merge the active segment with the next |
| `Tab` | Focus the text input (switches to "input mode"). With no segment active — you clicked the waveform rather than a line — it takes the segment the cursor is in, or the next one after it, and selects that segment's audio, exactly as clicking the line would. |
| `i` / `o` | Zoom in / out |
| `z` | Toggle zoom |
| `r` | Refresh waveform |
| `b` / `e` | Switch to "selection-from-beg" / "selection-from-end" mode |
| `w` | Switch to window mode |
| `f` `d` `s` `a` | Move cursor left, increasing step (~30ms / 100ms / 500ms / 2s) |
| `j` `k` `l` `;` | Move cursor right, increasing step (same scale) |
| `↑` / `↓` / `n` | Active line: previous / next / next |
| `q` | Settings |
| `h` | Show help screen |
| `D` (Shift+D) | Delete-all confirm |
| `u` | Upload transcript |
| `0` | Open spectrogram |

**Window mode** (`w` from cursor): same `f d s a j k l ;` keys move the **visible window** instead of the cursor. `c` returns to cursor mode.

**Selection mode** (`b` or `e` from cursor): same `f d s a j k l ;` keys move the **selection's left or right edge**. `c` returns to cursor mode.

**Input mode** (when a segment textarea is focused — entered via `Tab` or by clicking on a segment row):

| Key | Action |
|---|---|
| Plain typing | Edits the segment's text (debounced save after 1s, flushes on blur) |
| `Esc` / `/` | Open mode menu |
| `Enter` | Move active line to next, play current span |
| `Tab` | Refocus the keyboard div (leave input mode) |
| `↑` / `↓` | Previous / next active line |
| `Ctrl+Space` | Play current span |
| `Ctrl+,` | Split at cursor |
| `Ctrl+m` | Merge with following |
| `Ctrl+s` | **Set speaker** (opens speaker help screen → press `n` for new → input screen → type → Enter; or press the assigned letter for an existing speaker) |
| `Ctrl+[` | **Open section** (opens section help screen → `n` for new → type → Enter) |
| `Ctrl+]` | **Close section** (extends the current section to include the active segment) |
| `Ctrl+\` | Show all sections |
| `Ctrl+v` | Validate transcript |
| `Ctrl+p` | Play head menu |
| `Ctrl+n` | Generic next |
| `Ctrl+r` / `Ctrl+u` / `Ctrl+l` / `Ctrl+g` | Wrap selection in tag: redact / unintelligible / laugh / sing |
| `Ctrl+j` | Add to (segment list) |
| `Ctrl+d` | Delete the active line (with confirm) |

Pressing any unmapped key in cursor mode opens the help screen.

On a kit whose kit type sets `transcribe_text_only` (§2.5.7), the keys that would change the transcript's *shape* — `Enter`, `,`, `m`, `D`, `u`, `Ctrl+d`, `Ctrl+,`, `Ctrl+m`, `Ctrl+j`, `Ctrl+s`, `Ctrl+[`, `Ctrl+]`, `Ctrl+\` — do nothing, and the cheat sheet (`h`) shows them struck through.

#### 2.5.4 Closing the kit (Done / Broken / Skip)

The ✓ icon opens the close-kit dialog. Three terminal states:

| Action | Effect | Role required |
|---|---|---|
| **Done** | Marks the kit `state='done'`, writes a `message='done'` Annotation. Frees the assignee. | Kit assignee. |
| **Broken** (after radio + optional comment) | Marks the kit `state='broken'`, writes a `message='broken'` Annotation with the comment. | Kit assignee. |
| **Skip** | Writes a `message='skip'` Annotation; workflow normally re-assigns a different kit. | Kit assignee. |

There's no role gate beyond "you're the assigned user" — the workflow only opened this kit for you in the first place.

#### 2.5.5 Read-only mode

Reachable directly via `/workflows/<workflow_id>/read_only/<kit_uid>` (`task_users#read_only`) — used when a system admin views someone else's in-progress kit, or when clicking a UID link in the Done Kits table. The same waveform/segments UI, but **all save endpoints reject** with `read_only=true` set on the kit object client-side. No keyboard shortcut creates segments or edits text in read-only mode.

#### 2.5.6 Comments ([kit type sets `comments`])

A comment is a remark about a stretch of audio — "speaker coughs here", "two people at once", "check this against the recording". It is **not** transcript: no transcript download, export or dashboard view includes comments, and adding one never changes the transcript.

The 💬 button in the header shows and hides the comments panel, which sits under the transcript. From the panel:

| What | How |
|---|---|
| Add a comment | Select a stretch of the waveform (or click a segment, and it uses that segment's span) and press **Comment on selection**. A row appears with the cursor already in it. |
| Write it | Type. It saves a second after you stop, the same way a segment's text does. Leaving the box or pressing `Enter` saves straight away; `Esc` abandons what you just typed. |
| Play the stretch it covers | Click its time range. |
| Remove it | The **×** at the end of its row. |

There's no keyboard shortcut — the panel's button is the only way in, so no key changes meaning when comments are switched on.

Comments are allowed even on a kit where the transcript itself is locked (§2.5.7): being unable to change the transcript's shape shouldn't mean being unable to note something about the audio.

#### 2.5.7 Transcribing an imported transcript ([kit type sets `transcribe_text_only`])

For work where the segments are decided in advance and the annotator's job is only to type what's said.

The kit type carries the `transcribe_text_only` constraint, and its **value** names which imported tier to read (`reference` if left as the default). When the kit opens, the tool finds the imported transcript whose document matches the kit's audio — matched on the file's stem, so a missing or extra `.wav`, a directory, or an `s3://` prefix makes no difference — and:

- Each imported span is shown as a **blue prompt** above the line you type into.
- On a kit with no segments yet, a segment is created at each imported span's times, empty. This happens once; coming back to the kit later doesn't create them again.
- From then on, **only the text may change**.

What that rules out — whether by key, by button, or by any other route:

| Not available | Why |
|---|---|
| Creating a segment | The imported spans are the segments. |
| Splitting, merging, deleting | The number of segments is fixed. |
| Moving a segment's start or end | The times are the imported ones. |
| Speaker, section | Neither is part of this kind of work. |

Comments (§2.5.6) remain available if the kit type also sets `comments`.

If no imported transcript matches the kit's audio, the tool says so in red under the waveform and leaves the kit alone — nothing is created and nothing is locked. The message names the tier it looked for *and* the tiers that document does have, which is usually the answer (a list imported as `ref` where the kit type asks for `reference`).

**Importing the transcripts themselves is not a dashboard feature.** They are loaded from a TSV on the server, by someone with shell access:

```bash
bin/rails imported:plan FILE=transcripts.tsv          # what it would store, storing nothing
bin/rails imported:tsv  FILE=transcripts.tsv NAME=reference
```

One file may hold many documents — a column names which — and each becomes its own imported transcript. `bin/rails imported:list` shows what's stored, and `imported:clear` takes an import back out.

### 2.6 Project files in S3 ([instance has per-project S3])

An instance can keep its audio and other files in one Amazon S3 bucket, divided into one area per project, with who may read and write each area following project membership. This is off unless the person who runs the instance has set it up (`S3_BUCKET`, `S3_ROLE_ARN` and `AWS_REGION` — see [Configuration](CONFIGURATION.md#per-project-s3)); with it off, none of this section applies and `s3://` sources work as they always have. With it on, the **Upload** column and **Make Upload Task** button appear on the Project Tasks tab (§2.3.2).

#### Who can do what

| What | Who |
|---|---|
| Read a project's files — play a kit's `s3://` audio, load its `s3://` transcript | **Project member who can open the kit** (§1, *Per-kit roles*). Being a member of a task, or a task admin, isn't enough on its own: you have to be in the project. |
| Add files to a project's area, including replacing a file by adding one with the same name | **Project member who is also a member of the project's upload task.** Project owners and admins are not exempt — an owner who wants to upload adds themselves to the upload task. |
| Choose the upload task | **Project owner**, or a portal manager (§2.3.2). |
| Give someone upload permission | **Task admin of the upload task** — add them as a task member (§2.4.6). They also need to be a project member. |
| Delete a project's files | **Nobody**, through the app. |

Access is worked out file by file, when the page needs the file, from memberships at that moment. The page is then given a link to that one file, which works for an hour to play it, or can be used within 15 minutes to upload it. **Adding** someone to a project or the upload task takes effect at once; they may need to reload a page that already refused them. **Removing** or deactivating someone, or their session ending, stops any new links straight away; a link their page already has keeps working until its time is up, for that file only.

#### Uploading

**Uploading** is done on the upload task's own page, when the task uses the **File Upload** kit type (*Upload and download tasks*, §2.3.2). Files can also be placed in the bucket directly by whoever runs the instance, under the project's folder, named by the project's ID (shown in the ID column of the Projects tab).

#### How an `s3://` source is found

With per-project S3 on, an `s3://` source names a path inside the kit's project, not a bucket. Whatever follows `s3://` is placed under the project's folder in the instance's one bucket:

| Kit in project 7 with source | Is read from |
|---|---|
| `s3://foo` | `7/foo` |
| `s3://interviews/day1/take1.wav` | `7/interviews/day1/take1.wav` |
| `s3://my-bucket/recordings/x.wav` | `7/my-bucket/recordings/x.wav` — the old bucket name is just a folder now |

The same applies to the files a JSON wrapper source points at (its `wav`, `tsv` and so on). Because everything a source says lands inside its own project's folder, no source can name another project's files.

`http(s)` sources, paths, and audio uploaded through the app are unaffected by this. An `http(s)` source has to be on a site the instance allows (`AUDIO_HOSTS`, [Configuration](CONFIGURATION.md)); when it isn't, the page names the site it refused.

#### When the app refuses a kit

Opening a kit with an `s3://` source — to work on it, or read-only — is refused with a message, instead of opening a page whose audio can't load, when:

- **"You are not a member of this kit's project, so you can't read its audio."** — you hold the kit, or are viewing it, but aren't in its project. A project owner or admin can add you on the Project Members tab (§2.3.3). This applies to system admins and portal managers too: they can see every project, but reading a project's files takes membership of it.
- **"This kit's task belongs to no project, so its s3:// audio has nowhere to be found."** — the task has lost its project. An administrator has to put it back in one.

