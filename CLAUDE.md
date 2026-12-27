# TaskTracker

A small React task list: add a task, double-click it to toggle its reminder,
delete it, and read an About page. A personal portfolio project, being finished
under issue #1 one small subitem at a time.

## Stack

- React 19, React Router 7 (`react-router-dom`), `react-icons`
- Vite for dev and build, Vitest with jsdom and Testing Library for tests
- `json-server` serves `db.json` on port 5000; `src/App.jsx` fetches
  `http://localhost:5000/tasks` directly

## Commands

- `npm run dev`: Vite dev server on http://localhost:5173
- `npm run server`: json-server on port 5000; the app shows no tasks without it
- `npm test`: run the Vitest suite once
- `npm run build`: production build into `dist/`
- `npm run preview`: serve the built app

## Layout

- `index.html`: Vite entry page, loads `src/main.jsx`
- `src/App.jsx`: state, data calls and routes
- `src/components/`: one component per file, `.jsx`
- `src/*.test.jsx`: tests, next to the code they cover

## Conventions

- Small PRs: one issue subitem per PR, nothing outside its scope.
- Tests with every change; `npm test` and `npm run build` pass before a PR opens.
- CI (`.github/workflows/ci.yml`) must be green before a PR is merged.
- Never rebase a pushed branch; bring it up to date with `git merge origin/main`.
- json-server rewrites `db.json` when the app is used. Restore it with
  `git checkout -- db.json` before committing.
- Default parameters for props, no `prop-types` or `defaultProps`.
