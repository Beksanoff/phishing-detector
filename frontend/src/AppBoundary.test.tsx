import { act, fireEvent, render, screen } from "@testing-library/react";
import { createRoot } from "react-dom/client";
import { afterEach, expect, it, vi } from "vitest";

import { App } from "./App";
import { AppBoundary } from "./AppBoundary";
import * as ui from "./components/ui";

afterEach(() => {
  window.history.replaceState(null, "", "/");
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

const fixtures = import.meta.glob("./api/fixtures/{scan_plain_legit,version}.json", { import: "default", eager: true });

it("shows the next person nothing of the last one when a verdict broke the page", async () => {
  const calls: string[] = [];
  vi.stubGlobal("fetch", vi.fn<typeof fetch>((path, init) => {
    const call = `${init?.method ?? "GET"} ${path as string}`;
    calls.push(call);
    if (call === "GET /api/session") {
      const login = calls.filter((made) => made === call).length === 1 ? "anna" : "ben";
      return Promise.resolve(Response.json({ user: { id: login, login, organisation: "acme", role: "analyst" } }));
    }
    return Promise.resolve(Response.json(fixtures[`./api/fixtures/${call === "POST /api/scan" ? "scan_plain_legit" : "version"}.json`]));
  }));
  const score = vi.spyOn(ui, "ScoreBar").mockImplementation(() => { throw new Error("private details"); });
  render(<AppBoundary><App /></AppBoundary>, { onCaughtError: vi.fn() });
  fireEvent.change(await screen.findByLabelText(/Raw email/), { target: { value: "a mail of anna's" } });
  fireEvent.click(screen.getByRole("button", { name: "Scan" }));
  expect((await screen.findByRole("alert")).textContent).toContain("couldn't display");
  expect(document.body.textContent).not.toMatch(/private details|anna/);
  score.mockRestore();
  retry();
  await screen.findByText("ben@acme");
  expect(screen.getByLabelText<HTMLTextAreaElement>(/Raw email/).value).toBe("");
  expect(screen.queryByText("Result")).toBeNull();
  expect(document.body.textContent).not.toContain("anna");
  expect(calls.filter((call) => call === "POST /api/scan")).toHaveLength(1); // and the scan isn't sent again
});
