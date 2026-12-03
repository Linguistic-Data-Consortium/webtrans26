// The work page for a kit type in a file-tool namespace (KitType#file_tool):
// the upload or download page in place of the transcription tool. Nothing of
// the waveform is loaded; the kit is only the record of what was done here.
import { mount } from 'svelte';
import FileUploadTool from '../components/file_upload_tool.svelte';
import FileDownloadTool from '../components/file_download_tool.svelte';
import { make_recorder } from './file_activity';

const TOOLS = { upload: FileUploadTool, download: FileDownloadTool };

function is_file_tool(hash){
    return !!(hash && TOOLS[hash.tool]);
}

function start_file_tool(hash){
    const kit = hash.initt || {};
    const log = hash.file_log || { last_iid: 0, records: [] };
    const recorder = make_recorder({ kit_uid: kit._id, task_user_id: kit.task_user_id, last_iid: log.last_iid });
    const target = document.createElement('div');
    (document.getElementById('main') || document.body).appendChild(target);
    // A page with events not yet in the log asks before it's closed.
    window.addEventListener('beforeunload', (e) => {
        if(recorder.state().pending > 0){
            e.preventDefault();
            e.returnValue = '';
        }
    });
    return mount(TOOLS[hash.tool], {
        target,
        props: { data: hash, recorder, records: log.records, read_only: kit.read_only === true }
    });
}

export { is_file_tool, start_file_tool };
