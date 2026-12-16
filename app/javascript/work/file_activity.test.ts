import { describe, it, expect, vi } from 'vitest';
import {
    event_messages, reply_problem, make_recorder,
    clean_folder, upload_path, upload_key, unique_name, zip_name, options_label, LAYOUTS
} from './file_activity';

describe('event_messages', () => {
    it('adds one group after last_iid and changes each child that has a value', () => {
        const { messages, last_iid, item_iid } = event_messages('upload', 40, {
            File: 'take1.wav', Key: '7/take1.wav', Bytes: 12, Replaced: 'no', Time: 't', Result: 'uploaded'
        });
        expect(item_iid).toBe(41);
        expect(last_iid).toBe(47);
        expect(messages[0]).toEqual({ node: '0', message: 'add',
            value: { value: '41:UploadListItem,42:File,43:Key,44:Bytes,45:Replaced,46:Time,47:Result' } });
        expect(messages.slice(1).map( (m) => [ m.node, m.value.value ] )).toEqual([
            [ 42, 'take1.wav' ], [ 43, '7/take1.wav' ], [ 44, '12' ], [ 45, 'no' ], [ 46, 't' ], [ 47, 'uploaded' ]
        ]);
    });

    it('still adds a child with no value, and sends no change for it', () => {
        const { messages } = event_messages('download', 0, { Task: '3 A', Kits: 0, Result: 'downloaded' });
        expect(messages[0].value.value).toBe('1:DownloadListItem,2:Task,3:Kits,4:Options,5:File,6:Time,7:Result');
        expect(messages.slice(1).map( (m) => m.node )).toEqual([ 2, 3, 7 ]);
    });

    it('matches the server namespaces (KitType::FILE_TOOLS)', () => {
        expect(LAYOUTS.upload.children.join(' ')).toBe('File Key Bytes Replaced Time Result');
        expect(LAYOUTS.download.children.join(' ')).toBe('Task Kits Options File Time Result');
    });
});

describe('reply_problem', () => {
    const { messages } = event_messages('download', 0, { Task: 'x' });
    it('accepts a reply answering each message in order', () => {
        expect(reply_problem(messages, [ { old_id: 0, message: 'add' }, { old_id: 2, message: 'change' } ])).toBeNull();
    });
    it('reports an error, a redirect, a short reply or a change on another node', () => {
        expect(reply_problem(messages, [ { error: 'This tree is locked.' } ])).toBe('This tree is locked.');
        expect(reply_problem(messages, [ { redirect: '/' } ])).toMatch(/elsewhere/);
        expect(reply_problem(messages, [ { old_id: 0 } ])).toMatch(/unexpected/);
        expect(reply_problem(messages, [ { old_id: 0 }, { old_id: 9 } ])).toMatch(/different node/);
    });
});

describe('make_recorder', () => {
    const ok = (body) => {
        const sent = JSON.parse(body.json);
        return Promise.resolve(sent.messages.map( (m) => ({ old_id: m.message === 'add' ? 0 : m.node, message: m.message }) ));
    };

    it('writes events in order, each continuing from the last', async () => {
        const post = vi.fn( (_url, body) => ok(body) );
        const r = make_recorder({ kit_uid: 'K1', task_user_id: 5, last_iid: 10, post });
        const a = r.record('upload', { File: 'a' });
        const b = r.record('upload', { File: 'b' });
        expect(await a).toBe(11);
        expect(await b).toBe(18);
        expect(post).toHaveBeenCalledTimes(2);
        const first = JSON.parse(post.mock.calls[0][1].json);
        expect(post.mock.calls[0][1].task_user_id).toBe(5);
        expect(first.kit_uid).toBe('K1');
        expect(first.messages[0].value.value.startsWith('11:UploadListItem')).toBe(true);
        expect(JSON.parse(post.mock.calls[1][1].json).messages[0].value.value.startsWith('18:UploadListItem')).toBe(true);
    });

    it('holds a failed event and what is behind it until retry, then sends the same iids', async () => {
        let fail = true;
        const post = vi.fn( (_url, body) => fail
            ? Promise.reject(Object.assign(new Error('x'), { session_expired: true }))
            : ok(body) );
        const states = [];
        const r = make_recorder({ kit_uid: 'K', task_user_id: 1, last_iid: 0, post });
        r.subscribe( (s) => states.push(s) );
        const a = r.record('download', { Task: 'a' });
        const b = r.record('download', { Task: 'b' });
        await new Promise( (res) => setTimeout(res, 0) );
        expect(r.state().failure).toEqual({ message: 'your session has ended', session_expired: true });
        expect(r.state().pending).toBe(2);
        expect(post).toHaveBeenCalledTimes(1);

        fail = false;
        await r.retry();
        expect(await a).toBe(1);
        expect(await b).toBe(8);
        expect(r.state()).toEqual({ pending: 0, failure: null });
        expect(JSON.parse(post.mock.calls[1][1].json).messages[0].value.value.startsWith('1:')).toBe(true);
    });
});

describe('upload keys', () => {
    it('cleans a folder', () => {
        expect(clean_folder('')).toBe('');
        expect(clean_folder(' /a//b/ ')).toBe('a/b');
        expect(clean_folder('a\\b\\.\\c')).toBe('a/b/c');
        expect(clean_folder('a/../b')).toBeNull();
        expect(clean_folder('/')).toBeNull();
    });
    it('puts the file under the project prefix', () => {
        expect(upload_key(7, 'interviews', 'take1.wav')).toBe('7/interviews/take1.wav');
        expect(upload_key(7, '', 'C:\\x\\take1.wav')).toBe('7/take1.wav');
        expect(upload_path('a/b', 'f.wav')).toBe('a/b/f.wav');
        expect(upload_key(7, '..', 'f.wav')).toBeNull();
        expect(upload_key(7, '', '..')).toBeNull();
    });
});

describe('downloads', () => {
    it('names the zip safely', () => {
        expect(zip_name('My Project', 'Task #1 / done')).toBe('My_Project-Task_1_done-transcripts.zip');
        expect(zip_name('', '')).toBe('transcripts.zip');
    });
    it('labels the options', () => {
        expect(options_label({ speaker: true, section: false, headers: true })).toBe('speaker, headers');
        expect(options_label({})).toBe('none');
    });
});

describe("unique_name", () => {
  it("leaves a name alone when nothing has it", () => {
    expect(unique_name("20261216T120000.wav", [])).toBe("20261216T120000.wav");
  });

  it("suffixes before the extension, not after it", () => {
    expect(unique_name("take.wav", ["take.wav"])).toBe("take-2.wav");
  });

  it("keeps counting past the first suffix", () => {
    expect(unique_name("take.wav", ["take.wav", "take-2.wav"])).toBe("take-3.wav");
  });

  it("skips a suffix already in use rather than overwriting it", () => {
    expect(unique_name("take.wav", ["take.wav", "take-3.wav"])).toBe("take-2.wav");
    expect(unique_name("take.wav", ["take.wav", "take-2.wav", "take-3.wav"])).toBe("take-4.wav");
  });

  it("handles a name with no extension", () => {
    expect(unique_name("notes", ["notes"])).toBe("notes-2");
  });

  it("treats a leading dot as the whole name, not an extension", () => {
    expect(unique_name(".hidden", [".hidden"])).toBe(".hidden-2");
  });

  it("accepts a Set as well as an array", () => {
    expect(unique_name("take.wav", new Set(["take.wav"]))).toBe("take-2.wav");
  });
});
