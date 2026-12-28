import { act, fireEvent, render, screen } from "@testing-library/react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";

import { App } from "./App";
import { AppBoundary } from "./AppBoundary";
import * as ui from "./components/ui";

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const retry = () => fireEvent.click(screen.getByRole("button", { name: "Try again" }));

it("tries a persistent render failure once per click and keeps the exception off the page", () => {
  function Broken(): never {
    throw new Error("private details");
  }
  const caught = vi.fn();
  render(<AppBoundary><Broken /></AppBoundary>, { onCaughtError: caught });
  expect(caught).toHaveBeenCalledTimes(1);
  expect(screen.getByRole("alert").textContent).toContain("couldn't display");
  retry();
  expect(caught).toHaveBeenCalledTimes(2);
  expect(screen.getByRole("alert")).toBeTruthy();
  expect(document.body.textContent).not.toContain("private details");
});

it("mounts the recovery screen through the real entry point", async () => {
  const host = document.createElement("div");
  host.id = "root";
  document.body.append(host);
  const root = createRoot(host, { onCaughtError: vi.fn() });
  // Keep the root so the test can unmount the application after main.tsx runs.
  vi.doMock("react-dom/client", () => ({ createRoot: () => root }));
  vi.stubGlobal("BroadcastChannel", undefined);
  vi.stubGlobal("fetch", () => Promise.resolve(Response.json({}, { status: 401 })));
  try {
    await act(async () => { await import("./main"); });
    expect(host.contains(screen.getByRole("alert"))).toBe(true);
    expect(screen.getByRole("button", { name: "Try again" })).toBeTruthy();
  } finally {
    vi.doUnmock("react-dom/client");
    act(() => root.unmount());
    host.remove();
  }
});

it.each(["missing", "blocked"])("recovers after the browser channel was %s", async (reason) => {
  const channel = globalThis.BroadcastChannel;
  vi.stubGlobal("BroadcastChannel", reason === "missing" ? undefined : class {
    constructor() {
      throw new DOMException("private details", "SecurityError");
    }
  });
  const calls = vi.fn<typeof fetch>(() => Promise.resolve(Response.json({ error: "authentication required" }, { status: 401 })));
  vi.stubGlobal("fetch", calls);
  render(<AppBoundary><App /></AppBoundary>, { onCaughtError: vi.fn() });
  expect(await screen.findByRole("alert")).toBeTruthy();
  expect(document.body.textContent).not.toContain("private details");
  vi.stubGlobal("BroadcastChannel", channel);
  retry();
  expect(await screen.findByRole("heading", { name: "Sign in" })).toBeTruthy();
  expect(screen.queryByRole("alert")).toBeNull();
  expect(calls.mock.calls.map(([path, init]) => [init?.method ?? "GET", path])).toEqual([
    ["GET", "/api/session"], ["GET", "/api/session"],
  ]);
});

it("leaves an ordinary 503 to the session page", async () => {
  vi.stubGlobal("fetch", () => Promise.resolve(Response.json({ error: "service temporarily unavailable" }, { status: 503 })));
  render(<AppBoundary><App /></AppBoundary>);
  expect((await screen.findByRole("alert")).textContent).toBe("service temporarily unavailable");
  expect(screen.getByRole("button", { name: "Sign out" })).toBeTruthy();
});

it.each(["active", "expired"])("does not resend a scan after a render failure with an %s session", async (session) => {
  const fixtures = import.meta.glob("./api/fixtures/{scan_plain_legit,version}.json", { import: "default", eager: true });
  const writes: (RequestInfo | URL)[] = [];
  let sessions = 0;
  vi.stubGlobal("fetch", vi.fn<typeof fetch>((path, init) => {
    if (init?.method === "POST") {
      writes.push(path);
      return Promise.resolve(Response.json(fixtures["./api/fixtures/scan_plain_legit.json"]));
    }
    if (path === "/api/session") {
      sessions++;
      return Promise.resolve(sessions === 1 || session === "active"
        ? Response.json({ user: { id: "1", login: "anna", organisation: "demo", role: "employee" } })
        : Response.json({ error: "authentication required" }, { status: 401 }));
    }
    return Promise.resolve(Response.json(fixtures["./api/fixtures/version.json"]));
  }));
  const score = vi.spyOn(ui, "ScoreBar").mockImplementation(() => { throw new Error("private details"); });
  render(<AppBoundary><App /></AppBoundary>, { onCaughtError: vi.fn() });
  fireEvent.change(await screen.findByLabelText(/Raw email/), { target: { value: "private draft" } });
  fireEvent.click(screen.getByRole("button", { name: "Scan" }));
  await screen.findByRole("button", { name: "Try again" });
  expect(score).toHaveBeenCalled();
  expect(screen.queryByLabelText(/Raw email/)).toBeNull();
  expect(document.body.textContent).not.toMatch(/private details|private draft|anna@demo/);
  retry();
  if (session === "active") {
    expect((await screen.findByLabelText<HTMLTextAreaElement>(/Raw email/)).value).toBe("");
  } else {
    await screen.findByRole("heading", { name: "Sign in" });
  }
  expect(sessions).toBe(2);
  expect(writes).toEqual(["/api/scan"]);
});
