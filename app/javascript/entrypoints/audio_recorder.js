// The /audio_recorder page. One component, mounted into the div the view
// provides; there is no kit and no server state behind it.
import { mount } from 'svelte';
import AudioRecorder from '../components/audio_recorder.svelte';

const target = document.getElementById('audio_recorder');
if (target) mount(AudioRecorder, { target });
