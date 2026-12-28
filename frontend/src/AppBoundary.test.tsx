import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";

import { App } from "./App";
import { AppBoundary } from "./AppBoundary";

afterEach(() => vi.unstubAllGlobals());

it("offers a manual retry without showing the exception when rendering fails", () => {
  function Broken(): never {
    throw new Error("private details");
  }
  render(<AppBoundary><Broken /></AppBoundary>, { onCaughtError: vi.fn() });
  expect(screen.getByRole("alert").textContent).toContain("couldn't display");
  expect(document.body.textContent).not.toContain("private details");
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  expect(screen.getByRole("alert")).toBeTruthy();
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
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  expect(await screen.findByRole("heading", { name: "Sign in" })).toBeTruthy();
  expect(screen.queryByRole("alert")).toBeNull();
  for (const [path, init] of calls.mock.calls) {
    expect(path).toBe("/api/session");
    expect(init?.method ?? "GET").toBe("GET");
  }
});
