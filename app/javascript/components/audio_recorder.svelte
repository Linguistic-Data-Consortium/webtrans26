<script>
  // Record from the microphone and hand back a WAV. Capture happens entirely in
  // the browser; where the result goes is the caller's business:
  //
  //   offer_download   show a Save link, for keeping the take on this machine
  //   onrecorded(file) called once per take with a File, for a caller that
  //                    wants to do something else with it (the upload tool
  //                    queues it)
  //
  // Both may be on at once, and with neither the take can only be played back.
  // This component makes no claim about where the audio goes — a caller that
  // uploads and a caller that does not would need opposite wording, so the
  // page says it, not this file.
  //
  // Named audio_recorder rather than recorder because "recorder" already means
  // something else here — work/file_activity.js's make_recorder, which records
  // what a file tool did, not sound.
  import Meter from '../lib/ldcjs/audio/meter.svelte'
  import {
    getUserMedia,
    create_blob,
    filename_from_date,
    create_node_graph,
    get_audio_context,
  } from '../lib/ldcjs/audio/main.js'
  import { WaveRiff } from '../lib/ldcjs/audio/wave_riff.js'

  let { offer_download = true, onrecorded = null } = $props()

  let stream            // MediaStream, live only while recording
  let recording_object  // the node graph create_node_graph returns
  let audio_context

  let streaming = $state(false)   // currently capturing
  let meter_level = $state(0)
  let blob = $state(null)         // the finished WAV
  let blob_url = $state(null)     // object URL, for playback and the download
  let filename = $state('')
  let error = $state('')

  const new_builder = () => new WaveRiff('recorder')

  const rms = (time_domain) => {
    let sum = 0
    for (let i = 0; i < time_domain.length; i++) sum += time_domain[i] * time_domain[i]
    return Math.sqrt(sum / time_domain.length)
  }
  const analyzef = (time_domain) => (meter_level = rms(time_domain))

  // The worklet module has to be registered on the context before use. It is
  // served from public/, so script-src 'self' covers it and the CSP needs no
  // change.
  async function ensure_context() {
    if (!audio_context) {
      audio_context = get_audio_context()
      await audio_context.resume()
      await audio_context.audioWorklet.addModule('/recording_processor.js')
    }
    return audio_context
  }

  async function access_hardware() {
    if (!stream) stream = await getUserMedia()
    return stream
  }

  // create_node_graph's destroy() only stops the stream's tracks when there is
  // a MediaRecorder, and there isn't one — the worklet replaced it — so the
  // microphone stays open after a take unless it is closed here. On a page
  // whose whole claim is that nothing leaves the machine, leaving the
  // recording indicator lit between takes is the wrong signal.
  function release_hardware() {
    if (!stream) return
    for (const t of stream.getTracks()) t.stop()
    stream = null
  }

  async function start() {
    error = ''
    try {
      await access_hardware()
      await ensure_context()
    } catch (e) {
      console.error(e)
      error = 'Could not use the microphone. The browser may have refused permission, ' +
              'or the page may not be on https, which it needs to ask.'
      return
    }

    // A new take replaces the last one, and its object URL goes with it —
    // otherwise every take holds its audio in memory for the life of the page.
    if (blob_url) {
      URL.revokeObjectURL(blob_url)
      blob_url = null
    }
    blob = null
    filename = filename_from_date()

    recording_object = create_node_graph({
      stream,
      record: true,
      analyzef,
      script_processor: false,
      audio_worklet: true,
    })
    window.ldc.vars.loop.set('stream_callback', recording_object.analyze)

    // On stop the worklet posts the captured Float32 chunks back. Releasing
    // the microphone waits for that message rather than happening in stop(),
    // so the hand-back cannot race the teardown.
    if (recording_object.worklet) {
      recording_object.worklet.port.onmessage = (e) => {
        const chunks = e.data
        if (chunks && chunks.length) {
          blob = create_blob(chunks, new_builder())
          blob_url = URL.createObjectURL(blob)
          // A File rather than the Blob: the name is what a caller uploading
          // it will use, and a Blob has none.
          if (onrecorded) onrecorded(new File([blob], `${filename}.wav`, { type: 'audio/wav' }))
        } else {
          error = 'Nothing was captured. Check that the right input device is selected.'
        }
        release_hardware()
      }
    }
    streaming = true
  }

  function stop() {
    streaming = false
    meter_level = 0
    if (recording_object) {
      recording_object.destroy()   // posts 'stop'; the worklet returns the chunks
      window.ldc.vars.loop.delete('stream_callback')
      // With a worklet the microphone is released when the chunks arrive. If
      // there is none there is no message to wait for, so release now.
      if (!recording_object.worklet) release_hardware()
    }
  }
</script>

<div class="recorder">
  {#if error}<p class="error">{error}</p>{/if}

  <div class="controls">
    {#if !streaming}
      <button onclick={start}>{blob ? 'Record again' : 'Record'}</button>
    {:else}
      <button onclick={stop}>Stop</button>
    {/if}
  </div>

  {#if streaming}
    <div class="meter"><Meter v={meter_level} clipped={0.99} /></div>
  {/if}

  {#if blob && !streaming}
    <div class="playback">
      <audio controls src={blob_url}></audio>
      {#if offer_download}
        <a class="save" href={blob_url} download={`${filename}.wav`}>Save {filename}.wav</a>
      {/if}
    </div>
  {/if}
</div>

<style>
  .recorder { display: flex; flex-direction: column; gap: 1rem; max-width: 640px; }
  .controls button { padding: 0.5rem 1rem; }
  .error { color: #b00020; }
  .playback { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
  .save { font-weight: 600; }
</style>
