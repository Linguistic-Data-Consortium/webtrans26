// The upload and download tools' record of what the user did: one group per
// event in the kit's annotation log, in a namespace of its own (FileUpload,
// FileDownload — KitType::FILE_TOOLS on the server, which must list the same
// children in the same order).
//
// An event is written the way the transcription tool writes a segment: an
// `add` naming the whole group, then a `change` per child carrying its value.
// The group has no Arc and no anchors — an event is not a span of audio — so
// Kit#graph_projection reads it as an arc with no ends and one label per
// child, and the transcript projection (segments/sections) ignores it.
//
//   add     "41:UploadListItem,42:File,43:Key,44:Bytes,45:Replaced,46:Time,47:Result"
//   change  42 "take1.wav"
//   change  43 "7/interviews/take1.wav"
//   ...
//
// Each event is sent once it has happened, successfully or not, so the record
// says what was done rather than what was attempted.

import { postp_no_catch } from '../lib/ldcjs/getp';

export const LAYOUTS = {
    upload:   { item: 'UploadListItem',   children: [ 'File', 'Key', 'Bytes', 'Replaced', 'Time', 'Result' ] },
    download: { item: 'DownloadListItem', children: [ 'Task', 'Kits', 'Options', 'File', 'Time', 'Result' ] }
};

// The messages that record one event, and the iid to resume from after them.
// `values` is keyed by child name; a child left out is still added, with no
// value. last_iid is the high-water mark (ARCHITECTURE.md, Invariants): the
// next group starts above it, never at the graph's highest surviving iid.
export function event_messages(tool, last_iid, values){
    const layout = LAYOUTS[tool];
    if(!layout) throw new Error(`no record layout for ${tool}`);
    let iid = Number(last_iid) || 0;
    const item = ++iid;
    const children = layout.children.map( (name) => ({ name, iid: ++iid }) );
    const group = [ `${item}:${layout.item}`, ...children.map( (c) => `${c.iid}:${c.name}` ) ].join(',');
    const messages = [ { node: '0', message: 'add', value: { value: group } } ];
    for(const c of children){
        const v = values[c.name];
        if(v == null || v === '') continue;
        messages.push({ node: c.iid, message: 'change', value: { value: String(v) } });
    }
    return { messages, last_iid: iid, item_iid: item };
}

// Whether the server's reply answers these messages: one entry each, in order,
// none an error or a redirect, every change on the iid it was sent for.
export function reply_problem(messages, reply){
    if(!Array.isArray(reply) || reply.length !== messages.length){
        const first = Array.isArray(reply) && reply[0];
        if(first && first.error) return first.error;
        if(first && first.redirect) return 'the server sent this page elsewhere';
        return 'the server gave an unexpected reply';
    }
    for(let i = 0; i < messages.length; i++){
        const r = reply[i] || {};
        if(r.error) return r.error;
        if(r.redirect) return 'the server sent this page elsewhere';
        if(messages[i].message === 'change' && Number(r.old_id) !== Number(messages[i].node)){
            return 'the server recorded a different node';
        }
    }
    return null;
}

// Writes events one at a time, in order, each continuing from the last one's
// iids. A failed write is not skipped: the events behind it wait, and retry()
// sends it again — after signing in again, say. `post` is replaceable for
// tests.
export function make_recorder({ kit_uid, task_user_id, last_iid, post = postp_no_catch, onchange = () => {} }){
    let next_iid = Number(last_iid) || 0;
    const queue = [];   // { tool, values, resolve }
    let busy = false;
    let failure = null; // { message, session_expired }
    const listeners = new Set([ onchange ]);

    function state(){
        return { pending: queue.length, failure };
    }
    function changed(){
        const s = state();
        for(const f of listeners) f(s);
    }
    // Called with the state now and on every change; returns an unsubscribe.
    function subscribe(f){
        listeners.add(f);
        f(state());
        return () => listeners.delete(f);
    }

    async function pump(){
        if(busy || failure) return;
        busy = true;
        try {
            while(queue.length && !failure){
                const e = queue[0];
                const { messages, last_iid: after, item_iid } = event_messages(e.tool, next_iid, e.values);
                const body = { kit_uid, client_time: Date.now(), messages };
                let problem = null;
                let expired = false;
                try {
                    const reply = await post('/annotations', { task_user_id, json: JSON.stringify(body) });
                    problem = reply_problem(messages, reply);
                }
                catch(err){
                    expired = !!(err && err.session_expired);
                    problem = expired ? 'your session has ended' : `the request failed${err && err.status ? ` (${err.status})` : ''}`;
                }
                if(problem){
                    failure = { message: problem, session_expired: expired };
                    break;
                }
                next_iid = after;
                queue.shift();
                e.resolve(item_iid);
                changed();
            }
        }
        finally {
            busy = false;
            changed();
        }
    }

    // Resolves with the event's iid once it's in the log.
    function record(tool, values){
        return new Promise( (resolve) => {
            queue.push({ tool, values, resolve });
            changed();
            pump();
        });
    }

    function retry(){
        failure = null;
        changed();
        return pump();
    }

    return { record, retry, state, subscribe };
}

// ── Upload keys ──────────────────────────────────────────────────────────
// Under per-project S3 everything a project has is under "<project id>/" in
// the one bucket, and a kit's s3://<path> source means <project id>/<path>
// (lib/ldcjs/s3_source.js). So a file uploaded to folder "interviews" as
// "take1.wav" is the key "7/interviews/take1.wav", and a kit reaches it as
// "s3://interviews/take1.wav".

// A folder typed by the user, made safe to put in a key: forward slashes
// only, no empty, "." or ".." segments, nothing leading or trailing. Returns
// null when nothing usable is left of a non-empty entry.
export function clean_folder(folder){
    const raw = String(folder || '').trim();
    if(!raw) return '';
    const parts = raw.replace(/\\/g, '/').split('/').map( (p) => p.trim() ).filter( (p) => p && p !== '.' );
    if(parts.some( (p) => p === '..' )) return null;
    return parts.join('/') || null;
}

// A file's name as it goes into the key: no path, no slashes.
export function clean_name(name){
    const base = String(name || '').split(/[\\/]/).pop().trim();
    return base && base !== '.' && base !== '..' ? base : null;
}

// A name not already in `taken`, by suffixing -2, -3 before the extension.
//
// Needed because an upload REPLACES a same-named file in the same folder, and
// that is not a visible error -- the second upload simply wins. Anything
// generating names from a clock (a recording named for the second it finished
// in) can collide, so the queue makes them unique rather than trusting the
// clock to.
export function unique_name(name, taken){
    const set = taken instanceof Set ? taken : new Set(taken || []);
    if(!set.has(name)) return name;
    const dot = name.lastIndexOf('.');
    const stem = dot > 0 ? name.slice(0, dot) : name;
    const ext = dot > 0 ? name.slice(dot) : '';
    let n = 2;
    while(set.has(`${stem}-${n}${ext}`)) n++;
    return `${stem}-${n}${ext}`;
}

// The path below the project's prefix, and the key with it.
export function upload_path(folder, name){
    const f = clean_folder(folder);
    const n = clean_name(name);
    if(f === null || n === null) return null;
    return f ? `${f}/${n}` : n;
}

export function upload_key(project_id, folder, name){
    const path = upload_path(folder, name);
    return path === null ? null : `${project_id}/${path}`;
}

// ── Downloads ────────────────────────────────────────────────────────────

// A zip's file name from the project and task names: letters, digits, dot,
// dash and underscore, so it is the same on every system it is saved to.
export function zip_name(project_name, task_name){
    const safe = (s) => String(s || '').trim().replace(/[^A-Za-z0-9._-]+/g, '_').replace(/^_+|_+$/g, '');
    return [ safe(project_name), safe(task_name), 'transcripts' ].filter(Boolean).join('-') + '.zip';
}

export function options_label({ speaker, section, headers }){
    const on = [ speaker && 'speaker', section && 'section', headers && 'headers' ].filter(Boolean);
    return on.length ? on.join(', ') : 'none';
}
