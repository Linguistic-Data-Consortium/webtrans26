import { afterEach, describe, expect, test } from "vitest";
import { hlt_endpoint, services_configured } from "./service_config";

// The hosted speech service's address comes from a meta tag the layout renders.
//
// This app is the public release, so it defaults to **empty**: an instance that
// has configured nothing must not fall back to LDC's own service and send a
// stranger's audio to a host they have never heard of.
function set_meta(name: string, content: string) {
  const el = document.createElement("meta");
  el.setAttribute("name", name);
  el.setAttribute("content", content);
  document.head.appendChild(el);
}

afterEach(() => {
  document.head.querySelectorAll('meta[name="hlt-endpoint"]')
    .forEach((el) => el.remove());
});

describe("unconfigured means unconfigured, not LDC", () => {
  test("no meta tag at all", () => {
    expect(hlt_endpoint()).toBe("");
    expect(services_configured()).toBe(false);
  });

  test("a present but empty tag", () => {
    set_meta("hlt-endpoint", "");

    expect(hlt_endpoint()).toBe("");
    expect(services_configured()).toBe(false);
  });
});

// Read on every call, not captured at import: some entry points load before the
// document is parsed, and a captured value would stick for the session.
test("reads what the layout rendered, whenever it did", () => {
  expect(services_configured()).toBe(false);

  set_meta("hlt-endpoint", "https://sad.example.org");

  expect(hlt_endpoint()).toBe("https://sad.example.org");
  expect(services_configured()).toBe(true);
});
