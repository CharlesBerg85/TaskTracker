# TaskTracker

A small React task list: add a task, edit it, mark it done, toggle its
reminder, delete it (with undo), and read an About page. A personal portfolio project, being finished
under issue #1 one small subitem at a time.

## Stack

- React 19, React Router 7 (`react-router-dom`), `react-icons`
- Vite for dev and build, Vitest with jsdom and Testing Library for tests
- Tasks live in the browser's localStorage under one versioned key
  (`tasktracker.tasks.v2`); `src/storage.js` is the only code that touches it
  and moves tasks over from the keys of earlier versions.
  There is no backend

## Commands

- `npm run dev`: Vite dev server on http://localhost:5173
- `npm test`: run the Vitest suite once
- `npm run build`: production build into `dist/`
- `npm run preview`: serve the built app

## Layout

- `index.html`: Vite entry page, loads `src/main.jsx`
- `src/App.jsx`: state and routes
- `src/storage.js`: load and save tasks, sample tasks for the first visit, ids
- `src/components/`: one component per file, `.jsx`
- `src/*.test.js` and `src/*.test.jsx`: tests, next to the code they cover

## Conventions

- Small PRs: one issue subitem per PR, nothing outside its scope.
- Tests with every change; `npm test` and `npm run build` pass before a PR opens.
- CI (`.github/workflows/ci.yml`) must be green before a PR is merged.
- Never rebase a pushed branch; bring it up to date with `git merge origin/main`.
- Read and write tasks through `src/storage.js`, never `localStorage` directly.
  Change the version in its key when the stored shape changes, and add the old
  key to `OLD_STORAGE_KEYS` so stored tasks are migrated, with a test.
- Default parameters for props, no `prop-types` or `defaultProps`.
