// Links to files in a project's S3 area, from the server — S3LinksController,
// aws/s3_project_prefixes.md.
//
// The browser holds no AWS credentials. It asks for one file at a time, naming
// the kit it has open, and gets a URL that reads or writes that file and
// nothing else, for a while. What it can't do is look around the bucket.

// Stop reusing a link this long before it expires, so audio that starts now
// isn't cut off a moment later.
const MARGIN_MS = 5 * 60 * 1000;

const read_links = new Map(); // kit and source → { link: Promise, expires_ms }

function csrf_headers(){
  const meta = typeof document !== 'undefined' && document.querySelector('meta[name="csrf-token"]');
  return meta ? { 'X-CSRF-Token': meta.content } : {};
}

// Rejects with the server's own message — "You are not a member of this kit's
// project", say — since that is what a person can act on.
async function ask(path, body){
  const res = await fetch(path, {
    method: 'POST',
    headers: { 'Accept': 'application/json', 'Content-Type': 'application/json', ...csrf_headers() },
    credentials: 'same-origin',
    body: JSON.stringify(body)
  });
  const reply = await res.json().catch(() => ({}));
  if(!res.ok) throw new Error(reply.error || `POST ${path} answered ${res.status}`);
  return reply;
}

// { url, expires_at } to read one of the kit's files, and with describe its
// { content_type, uid } as well. Opening a kit asks for the same file several
// times over, so a link is reused until it is nearly up. A refusal isn't kept.
function audio_link(kit_uid, source, { describe = false } = {}){
  const id = JSON.stringify([ kit_uid, source, describe ]);
  const had = read_links.get(id);
  if(had && had.expires_ms - MARGIN_MS > Date.now()) return had.link;

  const entry = { expires_ms: Infinity }; // until the server says
  entry.link = ask('/s3_links/audio', { kit_uid, source, describe }).then(
    (reply) => {
      entry.expires_ms = Date.parse(reply.expires_at);
      return reply;
    },
    (e) => {
      read_links.delete(id);
      throw e;
    }
  );
  read_links.set(id, entry);
  return entry.link;
}

// { url, path, key, exists } to write one file into the project's area. The
// server decides whether it may be uploaded (UploadLimits) and where it goes;
// exists is "yes", "no" or "unknown".
function upload_link(kit_uid, folder, file){
  return ask('/s3_links/upload', { kit_uid, folder, name: file.name, size: file.size });
}

// Send a File to an upload_link's url. A plain request rather than the AWS SDK:
// the link carries everything S3 needs to know.
async function put_file(url, file){
  let res;
  try {
    res = await fetch(url, {
      method: 'PUT',
      headers: { 'Content-Type': file.type || 'application/octet-stream' },
      body: file
    });
  }
  catch {
    // All the browser says is "Failed to fetch", for a dropped connection and
    // for a bucket that doesn't accept requests from this site alike.
    throw new Error("the file didn't reach S3 (the connection dropped, or the bucket's CORS rules don't allow this site)");
  }
  if(res.ok) return;
  const reply = await res.text().catch(() => '');
  const why = reply.match(/<Message>([^<]+)<\/Message>/)?.[1];
  throw new Error(`S3 refused: ${why || res.status}`);
}

// For tests: forget the links.
function _reset(){
  read_links.clear();
}

export { audio_link, upload_link, put_file, _reset };
