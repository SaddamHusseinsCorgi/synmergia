import { AppRoutes, preloadAllRoutes } from './App';

// The pages are route-split chunks (App.tsx). The prerender renders with
// renderToString, which cannot wait for a chunk, so every page is loaded
// before this module finishes evaluating; each route then renders its page
// synchronously, the same markup as when the pages were static imports.
await preloadAllRoutes();

// AppLayout (prestruct law): NO BrowserRouter here, ever. The published
// prestruct prerender ssrLoadModule()s this file and wraps <AppLayout /> in
// a StaticRouter; the browser entry (main.tsx -> App) supplies the
// BrowserRouter. This split guarantees a single react-router-dom
// instance through Vite's unified SSR module registry — the exact
// failure mode prestruct's AGENTS.md documents (two router contexts
// silently render every route as '/').
export default function AppLayout() {
  return <AppRoutes />;
}
