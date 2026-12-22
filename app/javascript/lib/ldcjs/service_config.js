// What the server says about this instance: where the hosted speech activity
// detection service lives, whether project S3 is on, and where the annotation
// guidelines are.
//
// The server puts them in meta tags (see config/application.rb and
// layouts/application.html.haml); this reads them, the same way getp.js reads
// the CSRF token.
//
// The service defaults to empty. This app is the public release, so an instance
// that has configured nothing must not fall back to LDC's own.
const DEFAULT_ENDPOINT = '';

// No default: this app is the public release, and the guidelines belong to
// whoever deploys it. Unconfigured, the help dialog reports that rather than
// opening somebody else's document.
const DEFAULT_GUIDELINES = '';

function meta(name, fallback){
    if(typeof document === 'undefined') return fallback;
    const el = document.querySelector(`meta[name="${name}"]`);
    const v = el && el.content;
    return (v && v.length) ? v : fallback;
}

// Read lazily rather than at import time: these modules are imported by tests
// and by code that runs before the document is parsed, and a value captured
// then would be the fallback for the rest of the session.
export function hlt_endpoint(){ return meta('hlt-endpoint', DEFAULT_ENDPOINT); }

// Whether this instance has anywhere to send the work. Callers use this to stay
// out of the way rather than to fail — hosted speech activity detection is
// optional, and an instance that hasn't configured it should say so, not raise.
export function services_configured(){
    return Boolean(hlt_endpoint());
}

// Whether per-project S3 is on: the server hands out a link to one file at a
// time in a project's area of the bucket (s3_links.js,
// aws/s3_project_prefixes.md). Absent means false, which is the safe direction:
// the page says uploading isn't set up instead of failing at it.
export function project_s3_available(){
    return meta('project-s3-available', 'false') === 'true';
}

// The annotation guidelines, opened by `h` then `5` from the main help dialog.
// It was a string literal in MainHelpDialog, so every instance opened LDC's own
// document whatever it was annotating.
//
// Empty means not configured, and the dialog says so rather than opening a
// blank window: an instance with no guidelines of its own has nothing useful to
// point at.
export function guidelines_url(){ return meta('guidelines-url', DEFAULT_GUIDELINES); }
export function guidelines_configured(){ return Boolean(guidelines_url()); }

export default { hlt_endpoint, services_configured, project_s3_available, guidelines_url, guidelines_configured };
