// Tells the server about a file this page made for someone to save, for the
// security log: DownloadsController. { what, kit_uid } or { what, task_id }.
//
// Nothing waits for it, and nothing is said if it fails: the file is already in
// the page.
import { postp } from './getp';

export function record_download(what){
    return postp('/downloads', what);
}
