import {
  BrowserRouter,
  Routes,
  Route,
  useLocation,
} from 'react-router-dom';
import { createElement, lazy, useEffect, useRef, type ComponentType } from 'react';
import { mountIslands } from 'prestruct/islands';
import { islands } from './AppIslands';
import { routeTitle } from './lib/routeMeta';

import SiteLayout from './components/SiteLayout';

// ===== Route-split pages =====
//
// Each page is its own chunk. They used to be static imports, so every page
// shipped every other page in one 1.4 MB script -- including the ~1 MB
// bundled godot_data.json that only /, /codex, /experiences and /admin read,
// and the codex build the lander ran at module scope. A page component is loaded on demand and then rendered
// directly: the prerender awaits preloadAllRoutes() (AppLayout.tsx) and the
// browser awaits preloadRoute(location) before hydrating (main.tsx), so the
// prerendered markup and the hydrated tree are the same synchronous page.
//
// A client-side navigation to a page whose chunk has not arrived yet suspends.
// The one Suspense boundary for that sits around SiteLayout's <Outlet />, so
// it is already on screen when the navigation starts: React Router navigates
// inside startTransition, and a transition that suspends under a boundary
// already shown keeps the old page up until the new one is ready. (Each page
// used to bring its own boundary; a boundary mounted by the navigation itself
// shows its empty fallback, which blanked <main> and pulled the footer up for
// the whole chunk fetch.) Once the page has hydrated, the other page chunks
// are fetched while the browser is idle (preloadRoutesWhenIdle), so most
// navigations do not wait at all.
//
// A chunk can fail to load: a tab left open across a deploy still asks for the
// old hashed chunk names, and Pages no longer serves them. The import rejects,
// and a rejected lazy() used to unmount the whole app to a blank page. Now the
// page that needed the chunk reloads its own URL once (reloadForChunk), which
// fetches the new HTML and its new chunk names. A failed preload alone never
// reloads; it is forgotten so the next attempt fetches again.
type PageModule = { default: ComponentType };
type LazyPage = ComponentType & { preload: () => Promise<ComponentType> };

const CHUNK_RELOAD_KEY = 'synmergia:chunk-reload';
const CHUNK_RELOAD_WINDOW_MS = 60_000;

/**
 * Reload the current URL after a route chunk failed to load: at most once per
 * URL per minute (a sessionStorage stamp), so a chunk that is really gone
 * cannot loop. Returns false when it did not reload (already tried, or no
 * storage to remember the try in).
 */
function reloadForChunk(): boolean {
  if (typeof window === 'undefined') return false;
  const target = window.location.pathname + window.location.search + window.location.hash;
  try {
    const now = Date.now();
    const prior = JSON.parse(window.sessionStorage.getItem(CHUNK_RELOAD_KEY) || 'null') as {
      url?: string;
      at?: number;
    } | null;
    if (prior && prior.url === target && typeof prior.at === 'number' && now - prior.at < CHUNK_RELOAD_WINDOW_MS) {
      return false;
    }
    window.sessionStorage.setItem(CHUNK_RELOAD_KEY, JSON.stringify({ url: target, at: now }));
  } catch {
    return false;
  }
  window.location.assign(target);
  return true;
}

function lazyPage(load: () => Promise<PageModule>): LazyPage {
  let loaded: ComponentType | null = null;
  let pending: Promise<ComponentType> | null = null;
  const preload = () => {
    if (!pending) {
      pending = load().then(
        (m) => (loaded = m.default),
        (err: unknown) => {
          pending = null;
          throw err;
        },
      );
    }
    return pending;
  };
  // React Router pushes the new URL before it renders, so when this loader
  // runs, location is already the page that failed. While the reload is under
  // way (or when it was already tried), the page stays suspended instead of
  // throwing: the header and footer stay up rather than a blank document.
  const Lazy = lazy(() =>
    preload().then(
      (Page) => ({ default: Page }),
      (err: unknown) => {
        console.error('[routes] page chunk failed to load', err);
        reloadForChunk();
        return new Promise<PageModule>(() => {});
      },
    ),
  );
  const Page = () => createElement(loaded ?? Lazy);
  return Object.assign(Page, { preload });
}

const LanderPage = lazyPage(() => import('./pages/LanderPage'));
const PlayPage = lazyPage(() => import('./pages/PlayPage'));
const CodexPage = lazyPage(() => import('./pages/CodexPage'));
const ExperiencesPage = lazyPage(() => import('./pages/ExperiencesPage'));
const LorePage = lazyPage(() => import('./pages/LorePage'));
const OpenSourcePage = lazyPage(() => import('./pages/OpenSourcePage'));
const PrivacyPage = lazyPage(() => import('./pages/PrivacyPage'));
const TermsPage = lazyPage(() => import('./pages/TermsPage'));
const RulesPage = lazyPage(() => import('./pages/RulesPage'));
const AccessibilityPage = lazyPage(() => import('./pages/AccessibilityPage'));
const AgentsPage = lazyPage(() => import('./pages/AgentsPage'));
const NotFoundPage = lazyPage(() => import('./pages/NotFoundPage'));
const AdminGate = lazyPage(() => import('./pages/AdminGate'));

// The route table: one list drives both <Routes> and the preloads, so a page
// can never render on the server and then miss its preload in the browser.
// `idle: false` keeps a page out of the idle preload: these four read the
// ~134 KB gzip godot_data chunk, which a reader of /privacy should not pay for
// unless they go there.
const ROUTES: Array<{ path: string; page: LazyPage; idle?: false }> = [
  { path: '/', page: LanderPage, idle: false },
  { path: '/experiences', page: ExperiencesPage, idle: false },
  { path: '/codex', page: CodexPage, idle: false },
  { path: '/lore', page: LorePage },
  { path: '/opensource', page: OpenSourcePage },
  { path: '/play', page: PlayPage },
  { path: '/privacy', page: PrivacyPage },
  { path: '/terms', page: TermsPage },
  { path: '/rules', page: RulesPage },
  { path: '/accessibility', page: AccessibilityPage },
  { path: '/agents', page: AgentsPage },
  { path: '/admin', page: AdminGate, idle: false },
];

/** Load the page a pathname renders (the `*` route when none matches). */
export function preloadRoute(pathname: string): Promise<unknown> {
  const path = pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
  const hit = ROUTES.find((r) => r.path.toLowerCase() === path.toLowerCase());
  return (hit ? hit.page : NotFoundPage).preload();
}

/** Load every page (the prerender renders them all synchronously). */
export function preloadAllRoutes(): Promise<unknown> {
  return Promise.all([...ROUTES.map((r) => r.page.preload()), NotFoundPage.preload()]);
}

/**
 * After hydration, fetch the light page chunks while the browser is idle, so a
 * navigation to them renders at once. Skipped when the reader asked to save
 * data. A failed preload is silent (lazyPage forgets it and the navigation
 * fetches again).
 */
export function preloadRoutesWhenIdle(): void {
  if (typeof window === 'undefined') return;
  const conn = (navigator as Navigator & { connection?: { saveData?: boolean } }).connection;
  if (conn?.saveData) return;
  const run = () => {
    for (const r of ROUTES) if (r.idle !== false) r.page.preload().catch(() => {});
    NotFoundPage.preload().catch(() => {});
  };
  if ('requestIdleCallback' in window) window.requestIdleCallback(run, { timeout: 4000 });
  else setTimeout(run, 2000);
}

// ===== SSR-safe layer (imports cleanly under the prerender's
// StaticRouter; no BrowserRouter inside) =====

function ScrollToTop() {
  const location = useLocation();
  const isFirst = useRef(true);
  useEffect(() => {
    if (typeof window !== 'undefined') {
      window.scrollTo({ top: 0, behavior: 'instant' as ScrollBehavior });
    }
    // Announce the new route to assistive tech: update the document title
    // (WCAG 2.4.2 Page Titled) and move focus to the main landmark so the
    // next Tab starts in the new content (WCAG 2.4.3 Focus Order). Skipped
    // on the first render so a fresh page load keeps its natural focus.
    if (typeof document !== 'undefined') {
      document.title = routeTitle(location.pathname);
      if (!isFirst.current) {
        const main = document.getElementById('main');
        if (main) main.focus({ preventScroll: true });
      }
    }
    isFirst.current = false;
    // Scan after every route change, including the first client render.
    // mountIslands is idempotent (WeakSet), so this is safe alongside the
    // post-unlock scan in PlayPage.
    const t = setTimeout(() => mountIslands(islands), 0);
    return () => clearTimeout(t);
  }, [location.pathname]);
  return null;
}

export function AppRoutes() {
  return (
    <>
      <ScrollToTop />
      <Routes>
        <Route element={<SiteLayout />}>
          {ROUTES.map(({ path, page: Page }) => (
            <Route key={path} path={path} element={<Page />} />
          ))}
          <Route path="*" element={<NotFoundPage />} />
        </Route>
      </Routes>
    </>
  );
}

// ===== Client entry: BrowserRouter lives only in the browser. =====

export default function App() {
  return (
    <BrowserRouter>
      <AppRoutes />
    </BrowserRouter>
  );
}
