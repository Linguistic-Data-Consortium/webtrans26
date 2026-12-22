// What a kit's s3:// source means — the one place that decides it.
//
//   s3://anything/at/all   → a file of this kit's, under its project's prefix
//
// There is one bucket, so nothing after s3:// is a bucket name: a source names a
// path under its project's prefix (aws/s3_project_prefixes.md). The browser
// doesn't work out the bucket or the key at all. It sends the server the
// source, and gets back a link to that one file if the kit has it and this user
// may read it (s3_links.js, S3LinksController).
//
// The server says whether project S3 is on, and for which kit
// (window.ldc_work_work.s3_project, set by set_s3_project). When it isn't, no
// s3:// source can be played.
import { audio_link } from './s3_links';

let project = null;

// { kit_uid, project_id } from the server, or nothing when project S3 is off.
// project_id may be null — a kit whose task has no project — and then no s3://
// source resolves at all.
function set_s3_project(p){
  project = (p && p.kit_uid) ? { kit_uid: p.kit_uid, project_id: p.project_id ?? null } : null;
}

function s3_project(){ return project; }

// Whether src is an s3:// source this page can get a link to. ctx defaults to
// the page's project context; tests pass their own.
function is_s3_source(src, ctx = project){
  return /^s3:\/\/./.test(src ?? '') && ctx?.project_id != null;
}

// Which string to resolve for manifest entry k: the entry's own name if it is
// an s3 source, else the manifest's value for it if that is. Both are looked at,
// in this order, at every site — before, some sites read one and some the other,
// and only the manifest's identity mapping hid the difference.
function entry_source(k, urls, ctx = project){
  if(is_s3_source(k, ctx)) return k;
  const v = urls && urls[k];
  if(is_s3_source(v, ctx)) return v;
  return null;
}

function not_resolvable(src){
  return Promise.reject(new Error(`not an s3 source this page can resolve: ${src}`));
}

// A link that reads src.
function signed_url_for(src, ctx = project){
  if(!is_s3_source(src, ctx)) return not_resolvable(src);
  return audio_link(ctx.kit_uid, src).then((x) => x.url);
}

// What a HEAD would say about src: { ContentType, Metadata: { uid } }.
function head_source(src, ctx = project){
  if(!is_s3_source(src, ctx)) return not_resolvable(src);
  return audio_link(ctx.kit_uid, src, { describe: true })
    .then((x) => ({ ContentType: x.content_type, Metadata: { uid: x.uid } }));
}

// Sign src and record the URL as urls[k] — what the per-file
// signed_url_for_audio helpers did.
function sign_into(urls, k, src, ctx = project){
  return signed_url_for(src, ctx).then((url) => {
    urls[k] = url;
    return { wav: k, wav_url: url };
  });
}

// Manifest entry k to something playable: { wav: k, wav_url }.
//
//   an s3 source (k itself or urls[k]) → signed
//   an http url                        → used as it stands
//   anything else in urls[k]           → used as it stands
//   an s3-looking value that won't resolve → alert, undefined
//   nothing in urls[k]                 → undefined
//
// The last two return undefined because that is what every copy this replaces
// returned, and callers test for it.
function resolve_audio(k, urls, ctx = project){
  if(/^http/.test(k)) urls[k] = k;
  const src = entry_source(k, urls, ctx);
  if(src) return sign_into(urls, k, src, ctx);
  if(!urls[k]) return undefined;
  if(String(urls[k]).startsWith('s3')){
    alert(/^s3:\/\/./.test(urls[k]) && !ctx
      ? `This kit's audio is in S3 (${urls[k]}), which isn't set up on this server.`
      : `can't find the audio for ${k} — the kit's source should be an s3:// url, an http url, or a path`);
    return undefined;
  }
  return Promise.resolve({ wav: k, wav_url: urls[k] });
}

export {
  set_s3_project,
  s3_project,
  is_s3_source,
  entry_source,
  signed_url_for,
  head_source,
  sign_into,
  resolve_audio
};
