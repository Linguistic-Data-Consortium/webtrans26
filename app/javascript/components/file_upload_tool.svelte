<script>
    // The upload task's page: send files to the project's area in S3 and
    // record each one in this kit (work/file_activity.js). The permission is
    // the S3 session's, built from upload-task membership on the server; this
    // page only explains it up front instead of letting S3 refuse.
    import { s3_session_available } from '../lib/ldcjs/service_config';
    import { head_object, put_object } from '../lib/ldcjs/s3_session';
    import { upload_key, upload_path, clean_folder } from '../work/file_activity';
    import FileActivityLog from './file_activity_log.svelte';

    let { data, recorder, records = [], read_only = false } = $props();

    const s3 = data.s3_project;
    const available = s3_session_available() && !!s3;
    const reason = !available
        ? 'Uploading needs per-project S3, which isn’t set up on this server.'
        : !data.upload_task_set
            ? 'This project has no upload task yet. Its owner chooses one on the Project Tasks tab.'
            : !data.may_upload
                ? 'You may not upload to this project: this task isn’t its upload task, or you’re not a project member.'
                : null;

    let folder = $state('');
    let chosen = $state([]);      // File objects
    let rows = $state([]);        // { name, path, status, error }
    let busy = $state(false);
    let input;

    const folder_ok = $derived(clean_folder(folder) !== null);

    function pick(e){
        chosen = Array.from(e.currentTarget.files || []);
        rows = [];
    }

    function describe(err){
        const m = err?.message || String(err);
        if(err?.name === 'AccessDenied' || /access denied/i.test(m)) return 'S3 refused: you may not write here';
        return m;
    }

    async function upload_one(file, row){
        const key = upload_key(s3.project_id, folder, file.name);
        let replaced = 'no';
        try {
            await head_object(s3.bucket, key);
            replaced = 'yes';
        }
        catch(err){
            // Not found is the usual case. Anything else, carry on and let the
            // put say whether it can write.
            if(!(err?.name === 'NotFound' || err?.$metadata?.httpStatusCode === 404)) replaced = 'unknown';
        }
        row.status = 'uploading';
        let result = 'uploaded';
        try {
            await put_object(s3.bucket, key, file, file.type || 'application/octet-stream');
            row.status = replaced === 'yes' ? 'uploaded (replaced)' : 'uploaded';
        }
        catch(err){
            result = `failed: ${describe(err)}`;
            row.status = 'failed';
            row.error = describe(err);
        }
        row.recording = true;
        const values = { File: file.name, Key: key, Bytes: file.size, Replaced: replaced,
                         Time: new Date().toISOString(), Result: result };
        recorder.record('upload', values).then( (iid) => {
            row.recording = false;
            records = [ ...records, { iid, name: 'UploadListItem', values } ];
        });
    }

    async function upload_all(){
        if(!chosen.length || !folder_ok) return;
        busy = true;
        rows = chosen.map( (f) => ({ name: f.name, path: upload_path(folder, f.name), status: 'waiting', error: null, recording: false }) );
        // One at a time: a long list of large files shouldn't contend for the
        // connection, and the record keeps the order they were chosen in.
        for(let i = 0; i < chosen.length; i++){
            await upload_one(chosen[i], rows[i]);
        }
        busy = false;
        chosen = [];
        if(input) input.value = '';
    }
</script>

<div class="max-w-4xl mx-auto mt-8 p-6 bg-white border border-gray-200 rounded-lg shadow-sm" data-testid="file-upload-tool">
    <h2 class="text-lg font-semibold text-gray-900">Upload files</h2>
    <p class="mt-1 text-sm text-gray-600">
        {data.project_name} · {data.task_name}
    </p>

    {#if read_only}
        <p class="mt-3 text-sm text-gray-700">A record of this user’s uploads.</p>
    {:else if reason}
        <p class="mt-4 p-3 rounded bg-amber-50 border border-amber-200 text-sm text-amber-900" data-testid="file-tool-reason">{reason}</p>
    {:else}
        <p class="mt-3 text-sm text-gray-700">
            Files go to this project’s area of the S3 bucket. A file with the same name in the
            same folder is replaced. Each upload is recorded below.
        </p>
        <div class="mt-4 grid gap-3 sm:grid-cols-[auto_1fr] sm:items-center">
            <label for="upload-folder" class="text-sm font-medium text-gray-700">Folder (optional)</label>
            <div>
                <input id="upload-folder" type="text" bind:value={folder} disabled={busy} placeholder="e.g. interviews/2026"
                       class="w-full max-w-md rounded border border-gray-300 px-3 py-1.5 text-sm" data-testid="upload-folder" />
                {#if !folder_ok}
                    <p class="mt-1 text-xs text-red-700">A folder can’t contain “..”.</p>
                {/if}
            </div>
            <label for="upload-files" class="text-sm font-medium text-gray-700">Files</label>
            <input id="upload-files" type="file" multiple onchange={pick} disabled={busy} bind:this={input}
                   class="block text-sm text-gray-700 file:mr-3 file:py-2 file:px-4 file:rounded file:border-0 file:bg-gray-100 file:text-gray-800 hover:file:bg-gray-200"
                   data-testid="upload-files" />
        </div>
        <div class="mt-4">
            <button type="button" onclick={upload_all} disabled={busy || !chosen.length || !folder_ok}
                    class="py-2 px-4 rounded bg-blue-600 text-white text-sm hover:bg-blue-700 disabled:opacity-50"
                    data-testid="upload-start">
                {busy ? 'Uploading…' : chosen.length > 1 ? `Upload ${chosen.length} files` : 'Upload'}
            </button>
        </div>

        {#if rows.length}
            <table class="mt-4 w-full text-sm">
                <thead><tr class="text-left text-gray-500">
                    <th class="py-1 pr-3 font-medium">File</th>
                    <th class="py-1 pr-3 font-medium">Kit source</th>
                    <th class="py-1 font-medium">Status</th>
                </tr></thead>
                <tbody>
                    {#each rows as row}
                        <tr class="border-t border-gray-100">
                            <td class="py-1 pr-3 break-all">{row.name}</td>
                            <td class="py-1 pr-3 font-mono text-xs break-all">s3://{row.path}</td>
                            <td class="py-1 {row.status === 'failed' ? 'text-red-700' : 'text-gray-700'}">
                                {row.status}{row.error ? `: ${row.error}` : ''}{row.recording ? ' · recording…' : ''}
                            </td>
                        </tr>
                    {/each}
                </tbody>
            </table>
            <p class="mt-2 text-xs text-gray-500">
                A kit in this project whose source is the <span class="font-mono">s3://</span> path shown reads that file.
            </p>
        {/if}
    {/if}

    <FileActivityLog {records} tool="upload" {recorder} />
</div>
