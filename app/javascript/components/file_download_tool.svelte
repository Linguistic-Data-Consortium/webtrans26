<script>
    // The download task's page: a zip of a task's done transcripts, the same
    // TSVs as the dashboard's Download Transcript, with each download recorded
    // in this kit (work/file_activity.js). Who may is Project#may_download? —
    // the server sends no task list to anyone else, and /kits/all refuses them.
    import { getp_no_catch } from '../lib/ldcjs/getp';
    import { create_transcript } from '../lib/ldcjs/waveform/download_transcript_helper';
    import { zip_name, options_label } from '../work/file_activity';
    import FileActivityLog from './file_activity_log.svelte';

    let { data, recorder, records = [], read_only = false } = $props();

    const tasks = data.tasks || [];
    const reason = !data.may_download
        ? 'You may not download this project’s work: you’re not a member of its download task.'
        : !tasks.length
            ? 'This project has no transcription tasks to download.'
            : null;

    let task_id = $state(tasks.find( (t) => t.done_kits > 0 )?.id ?? tasks[0]?.id);
    let include_speaker = $state(true);
    let include_section = $state(false);
    let include_headers = $state(true);
    let busy = $state(false);
    let message = $state(null);   // { text, error }

    const task = $derived(tasks.find( (t) => t.id == task_id ));

    function save(blob, name){
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = name;
        document.body.appendChild(a);
        a.click();
        a.remove();
        setTimeout( () => URL.revokeObjectURL(url), 60 * 1000 );
    }

    async function download(){
        const t = task;
        if(!t) return;
        busy = true;
        message = null;
        const file = zip_name(data.project_name, t.name);
        const options = options_label({ speaker: include_speaker, section: include_section, headers: include_headers });
        let kits = 0;
        let result;
        try {
            const kits_data = await getp_no_catch(`/kits/all?task_id=${t.id}&for=download`);
            if(!Array.isArray(kits_data)) throw new Error(kits_data?.error || 'the server refused');
            const zip = new window.JSZip();
            const folder = zip.folder('transcripts');
            for(const kit of kits_data){
                for(const s of kit.segments) s.section = { name: s.section };
                folder.file(`${kit.kit_uid}.tsv`,
                    create_transcript(kit.kit_uid, include_speaker, include_section, include_headers, kit.segments));
            }
            kits = kits_data.length;
            save(await zip.generateAsync({ type: 'blob' }), file);
            result = 'downloaded';
            message = { text: `${file}: ${kits} transcript${kits === 1 ? '' : 's'}.`, error: false };
        }
        catch(err){
            const why = err?.status === 403 ? 'the server refused: you may not download this task'
                      : err?.session_expired ? 'your session has ended; sign in again'
                      : err?.message || String(err);
            result = `failed: ${why}`;
            message = { text: `Couldn’t download: ${why}`, error: true };
        }
        const values = { Task: `${t.id} ${t.name}`, Kits: kits, Options: options, File: file,
                         Time: new Date().toISOString(), Result: result };
        busy = false;
        const iid = await recorder.record('download', values);
        records = [ ...records, { iid, name: 'DownloadListItem', values } ];
    }
</script>

<div class="max-w-4xl mx-auto mt-8 p-6 bg-white border border-gray-200 rounded-lg shadow-sm" data-testid="file-download-tool">
    <h2 class="text-lg font-semibold text-gray-900">Download transcripts</h2>
    <p class="mt-1 text-sm text-gray-600">
        {data.project_name} · {data.task_name}
    </p>

    {#if read_only}
        <p class="mt-3 text-sm text-gray-700">A record of this user’s downloads.</p>
    {:else if reason}
        <p class="mt-4 p-3 rounded bg-amber-50 border border-amber-200 text-sm text-amber-900" data-testid="file-tool-reason">{reason}</p>
    {:else}
        <p class="mt-3 text-sm text-gray-700">
            A zip of one tab-separated transcript per finished kit in the task you choose.
            Each download is recorded below.
        </p>
        <div class="mt-4 grid gap-3 sm:grid-cols-[auto_1fr] sm:items-center">
            <label for="download-task" class="text-sm font-medium text-gray-700">Task</label>
            <select id="download-task" bind:value={task_id} disabled={busy} data-testid="download-task"
                    class="w-full max-w-md rounded border border-gray-300 px-2 py-1.5 text-sm">
                {#each tasks as t}
                    <option value={t.id}>{t.name} ({t.done_kits} finished kit{t.done_kits === 1 ? '' : 's'})</option>
                {/each}
            </select>
            <span class="text-sm font-medium text-gray-700">Include</span>
            <div class="flex flex-wrap gap-4 text-sm text-gray-700">
                <label><input type="checkbox" bind:checked={include_headers} disabled={busy}> Headers</label>
                <label><input type="checkbox" bind:checked={include_speaker} disabled={busy}> Speaker</label>
                <label><input type="checkbox" bind:checked={include_section} disabled={busy}> Section</label>
            </div>
        </div>
        <div class="mt-4 flex items-center gap-3">
            <button type="button" onclick={download} disabled={busy || !task}
                    class="py-2 px-4 rounded bg-blue-600 text-white text-sm hover:bg-blue-700 disabled:opacity-50"
                    data-testid="download-start">
                {busy ? 'Preparing…' : 'Download'}
            </button>
            {#if message}
                <span class="text-sm {message.error ? 'text-red-700' : 'text-gray-700'}" data-testid="download-message">{message.text}</span>
            {/if}
        </div>
    {/if}

    <FileActivityLog {records} tool="download" {recorder} />
</div>
