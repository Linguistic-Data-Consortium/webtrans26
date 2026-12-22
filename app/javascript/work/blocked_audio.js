// Says so when the browser refuses to load audio from a site this instance
// doesn't allow (AUDIO_HOSTS; the AudioSources concern). The refusal reaches the
// code that asked as a plain "Failed to fetch", the same as a dropped
// connection, and the reason goes only to the console.
import { toast } from 'svelte-sonner';

export function report_blocked_audio(){
    const told = new Set();
    document.addEventListener('securitypolicyviolation', (e) => {
        if(!/^(connect|media)-src/.test(e.effectiveDirective)) return;
        let site;
        try { site = new URL(e.blockedURI).origin; } catch { return; }
        if(told.has(site)) return;
        told.add(site);
        toast.error(`This kit's audio is at ${site}, which this server doesn't allow. An administrator can add it to AUDIO_HOSTS.`,
                    { duration: Infinity });
    });
}
