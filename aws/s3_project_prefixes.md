# Per-project S3: how it works, and why

One bucket holds every project's files, each project's under its own id:
`<bucket>/7/interviews/take1.wav` belongs to project 7. Who may read and write
each area follows membership in the app. Setting it up in AWS is a checklist of
its own, [s3_project_role.md](s3_project_role.md).

## The browser gets links, never credentials

The browser reads and writes S3 directly, so audio doesn't pass through the
app's server. But it holds no AWS credentials. It asks the server for one file at
a time, and is given a **presigned URL**: a link that reads that one file, or
writes it, until it expires.

```
browser                        server                              AWS
  │  POST /s3_links/audio        │                                   │
  │  { kit_uid, source }         │                                   │
  ├─────────────────────────────▶│ may this user read this kit?      │
  │                              │ are they in its project?          │
  │                              │ is this one of the kit's files?   │
  │                              ├── sts:AssumeRole ────────────────▶│
  │                              │   (this project, reading only)    │
  │                              │◀──────────── credentials ─────────┤
  │◀──────── { url } ────────────┤ sign a link with them             │
  │                              │                                   │
  ├── GET url ──────────────────────────────────────────────────────▶│
```

An earlier version returned the credentials themselves, narrowed to the user's
projects, and let the browser do the signing. Narrowed or not, they could be
copied out of the page, and then:

- they read and listed everything in every project the person belonged to,
  outside the app, whatever the app's own rules on downloading said;
- they went on working for an hour after the person signed out, was signed out
  by the idle limit, or was deactivated;
- a file could be written with nothing to show for it in the upload task's
  record.

A link can be copied too, and works for whoever has it until it expires. What it
opens is one file that person had already been allowed to open. It contains an
access key id and a session token, which look alarming in a URL and are useless
without the secret key, which isn't in it.

## Who may do what

| | link | the server checks |
| --- | --- | --- |
| read | one of a kit's files, 1 hour | they may read the kit (`kit_reader?`), **and** are a member of its project (`User#s3_read_project_ids`) — administrators included |
| write | one file, 15 minutes | they hold the kit the upload is recorded in, **and** are a member of the project's upload task and of the project (`ProjectUser#may_write_s3?`) |
| list, delete | none | the app offers neither |

`S3LinksController` is where this is decided. The request names a kit and, for
reading, a source; the bucket and role come from configuration, and the project
from the kit.

**A kit's files** are its source and, when the source is a `.json` wrapper, the
audio and transcript the wrapper names (`KitS3Files`). The server reads the
wrapper itself. The browser saying that a kit includes a file isn't evidence
that it does, and without that check any kit would open every file in its
project to anyone who could guess a name.

**Where an upload goes** is worked out on the server too, from the folder and
file name (`UploadPath`). The page shows the same path beforehand, but the
server's is the one signed.

An upload link says how long it may take to *start*: S3 checks the time when a
request begins, so a large file can take longer than 15 minutes to arrive. A
read link lasts as long as it can, because the audio element streams from it
with range requests for as long as the page is open.

## One role, narrowed each time

The app's own identity may do one thing: assume the project-data role. That
role's policy reads and writes the whole bucket, and is only the ceiling. Each
time, the server passes a **session policy** (`S3SessionPolicy`) and what the
session can do is the intersection of the two: one project's prefix, and either
reading or writing. A mistake in building it can only narrow access further.

- **Nothing in AWS changes when a project or member is added.** That is what
  keeping the mapping in the database buys.
- **The policy stops at the project, not the file.** The signature already binds
  a link to its file, and a policy can't hold every character a file name can.
- **Listing** needs its own statement. `s3:ListBucket` is a bucket-level action,
  so it is scoped by a condition on `s3:prefix`, not by the resource. It is there
  so an upload can say whether it replaces a file: S3 answers a HEAD for a
  missing file with 403 unless the caller may list the bucket.
- **Every link gets a session of its own.** A link dies with the credentials that
  signed it, whatever it says, so sharing a session between requests would give
  out links with whatever time it had left. An hour is as long as a role assumed
  from another role may last.
- **The session is named for the user** (`u<id>`), so CloudTrail and S3's own
  logs say who a link was made for.

## What `s3://` means in a kit

There is one bucket, so a kit's source has no business naming one. Everything
after `s3://` is a path in the kit's project:

```
s3://take1.wav               →  <bucket>/<project id>/take1.wav
s3://interviews/take1.wav    →  <bucket>/<project id>/interviews/take1.wav
```

The project is the kit's task's. The database keeps the source as written. An
older source that names a bucket is therefore *reinterpreted*:
`s3://my-bucket/x.wav` is looked for at `<bucket>/<project id>/my-bucket/x.wav`.
Either the files have to be put there or the sources have to drop the bucket name.

In the browser, `lib/ldcjs/s3_source.js` is the one place that decides whether
something is an `s3://` source, and `lib/ldcjs/s3_links.js` asks for the link.

A kit whose project the user isn't in is refused before the page is drawn, with
the reason (`TaskUsersController#s3_source_refusal`). The link would be refused
anyway; this is so that the person is told why rather than shown a page whose
audio doesn't load.

## Checking it

`test/integration/s3_links_test.rb` covers who is given what, and
`test/system/project_s3_test.rb` sends a file and plays one in a real browser
against a stand-in for S3. Neither reaches AWS, so on a real instance check that:

- a kit plays, and an upload arrives;
- its link, opened after an hour, no longer works;
- the same link with the file name changed is refused.
