<script>
    // The kit's record of uploads or downloads (work/file_activity.js), newest
    // first, and what's happening to the ones not saved yet.
    import { LAYOUTS } from '../work/file_activity';

    let { records = [], tool, recorder = null } = $props();

    const columns = LAYOUTS[tool].children.filter( (c) => c !== 'Time' );
    const item = LAYOUTS[tool].item;
    const shown = $derived(records.filter( (r) => r.name === item ).slice().reverse());

    let rstate = $state({ pending: 0, failure: null });
    $effect( () => recorder ? recorder.subscribe( (s) => rstate = s ) : undefined );

    function when(iso){
        const d = iso ? new Date(iso) : null;
        return d && !isNaN(d) ? d.toLocaleString() : '';
    }
</script>

<div class="mt-8" data-testid="file-activity-log">
    {#if rstate.failure}
        <div class="mb-3 p-3 rounded bg-red-50 border border-red-200 text-sm text-red-900" data-testid="file-record-failure">
            {rstate.pending} {rstate.pending === 1 ? 'event isn’t' : 'events aren’t'} recorded yet: {rstate.failure.message}.
            {#if rstate.failure.session_expired}
                <a href="/session/new" target="_blank" rel="noopener" class="underline">Sign in again</a> in another tab, then
            {/if}
            <button type="button" class="ml-1 underline" onclick={() => recorder.retry()} data-testid="file-record-retry">try again</button>.
            Leaving this page loses {rstate.pending === 1 ? 'it' : 'them'}.
        </div>
    {/if}
    <h3 class="text-sm font-semibold text-gray-900">
        {tool === 'upload' ? 'Uploads' : 'Downloads'} recorded in this kit
    </h3>
    {#if shown.length}
        <table class="mt-2 w-full text-sm">
            <thead><tr class="text-left text-gray-500">
                <th class="py-1 pr-3 font-medium">When</th>
                {#each columns as c}<th class="py-1 pr-3 font-medium">{c}</th>{/each}
            </tr></thead>
            <tbody>
                {#each shown as r (r.iid)}
                    <tr class="border-t border-gray-100 align-top" data-testid="file-activity-row">
                        <td class="py-1 pr-3 whitespace-nowrap text-gray-600">{when(r.values.Time)}</td>
                        {#each columns as c}
                            <td class="py-1 pr-3 break-all {c === 'Result' && String(r.values[c] || '').startsWith('failed') ? 'text-red-700' : ''}">{r.values[c] ?? ''}</td>
                        {/each}
                    </tr>
                {/each}
            </tbody>
        </table>
    {:else}
        <p class="mt-2 text-sm text-gray-500">Nothing yet.</p>
    {/if}
</div>
