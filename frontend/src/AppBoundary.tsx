import { Component, type ReactNode } from "react";

// Outside the router and the session. Retry mounts a fresh App and asks who is signed in again.
export class AppBoundary extends Component<{ children: ReactNode }> {
  state = { failed: false };

  static getDerivedStateFromError() {
    return { failed: true };
  }

  render() {
    if (!this.state.failed) {
      return this.props.children;
    }
    return (
      <main className="mx-auto max-w-md px-4 py-12 text-slate-900">
        <h1 className="mb-6 text-lg font-semibold">Phishing triage</h1>
        <div role="alert" className="mb-5 space-y-2">
          <h2 className="text-xl font-semibold">We couldn't display this page</h2>
          <p className="text-sm text-slate-700">
            Try again. If the problem continues, open the app in another browser or contact your administrator.
          </p>
        </div>
        <button
          type="button"
          className="rounded-md bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-700 focus-visible:ring-2 focus-visible:ring-sky-600"
          onClick={() => this.setState({ failed: false })}
        >
          Try again
        </button>
      </main>
    );
  }
}
