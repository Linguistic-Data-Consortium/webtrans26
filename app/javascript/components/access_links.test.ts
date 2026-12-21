import { describe, expect, test } from "vitest";
import { access_link_rows, access_link_state_label } from "./access_links";

describe("access_link_state_label", () => {
  test("names each state the server can send", () => {
    expect(access_link_state_label("outstanding")).toBe("Waiting");
    expect(access_link_state_label("expired")).toBe("Ran out");
    expect(access_link_state_label("revoked")).toBe("Revoked");
    expect(access_link_state_label("used")).toBe("Used");
  });

  // A state nobody mapped should be visible, not invisible: a row saying
  // something odd is debuggable, a blank cell is not.
  test("shows an unmapped state through rather than blanking the cell", () => {
    expect(access_link_state_label("something_new")).toBe("something_new");
  });

  test("is blank only when there is genuinely nothing", () => {
    expect(access_link_state_label(undefined)).toBe("");
    expect(access_link_state_label(null)).toBe("");
  });
});

describe("access_link_rows", () => {
  const row = (over = {}) => ({ id: 1, name: "a", email: "a@b.c", state: "outstanding", activated: false, ...over });

  test("labels the link and the account separately", () => {
    const [ r ] = access_link_rows([ row() ]);
    expect(r.state).toBe("Waiting");
    expect(r.account).toBe("Not yet active");
  });

  // The combination that reads oddly but is correct: someone already signed
  // up who was sent a recovery link and used it.
  test("an active account with a used link is a recovery, not a contradiction", () => {
    const [ r ] = access_link_rows([ row({ state: "used", activated: true }) ]);
    expect(r.state).toBe("Used");
    expect(r.account).toBe("Active");
  });

  // The buttons branch on state_key, not on the label, so that renaming a
  // heading cannot change which actions appear.
  test("carries the raw state beside the label", () => {
    const [ r ] = access_link_rows([ row({ state: "revoked" }) ]);
    expect(r.state).toBe("Revoked");
    expect(r.state_key).toBe("revoked");
  });

  test("keeps every other field the table shows", () => {
    const [ r ] = access_link_rows([ row({ created_at: "2026-12-18", created_by: "pat" }) ]);
    expect(r.id).toBe(1);
    expect(r.email).toBe("a@b.c");
    expect(r.created_at).toBe("2026-12-18");
    expect(r.created_by).toBe("pat");
  });

  // The empty list is the case the old table got wrong by rendering nothing.
  test("maps an empty or missing list to an empty list, never undefined", () => {
    expect(access_link_rows([])).toEqual([]);
    expect(access_link_rows(undefined)).toEqual([]);
  });
});
