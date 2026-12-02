import React from 'react';
import ReactDOM from 'react-dom/client';
import App, { preloadRoute, preloadRoutesWhenIdle } from './App';
import './index.css';

const root = document.getElementById('root')!;
const app = (
  <React.StrictMode>
    <App />
  </React.StrictMode>
);

// Prestruct marks prerendered shells with data-server-rendered="true". Hydrate
// those so the static HTML is reused; plain dev/SPA loads still create a root.
// The page for this URL is a route-split chunk: load it first so the first
// render is the same synchronous tree the prerender produced (App.tsx).
function mount() {
  if (root.dataset.serverRendered === 'true') {
    ReactDOM.hydrateRoot(root, app);
  } else {
    ReactDOM.createRoot(root).render(app);
  }
  preloadRoutesWhenIdle();
}

preloadRoute(window.location.pathname).then(mount, mount);
