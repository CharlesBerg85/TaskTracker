import { fileURLToPath } from 'node:url'
import { normalizePath } from 'vite'
import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'

// Agent worktrees live in this project's .claude/ folder; watching them locks
// the folders on Windows, so they cannot be removed while the dev server runs.
// Only this project's own .claude/ is ignored: a glob like '**/.claude/**' would
// also match every file of a checkout that itself sits inside a worktree, and
// the dev server there would stop reacting to edits.
const comparable = (path) => {
  const normalized = normalizePath(path)
  return process.platform === 'win32' ? normalized.toLowerCase() : normalized
}
const ownClaudeDir = comparable(
  fileURLToPath(new URL('./.claude', import.meta.url))
)
const isInOwnClaudeDir = (path) => {
  const candidate = comparable(path)
  return candidate === ownClaudeDir || candidate.startsWith(`${ownClaudeDir}/`)
}

export default defineConfig({
  plugins: [react()],
  server: {
    watch: {
      ignored: [isInOwnClaudeDir],
    },
  },
  test: {
    environment: 'jsdom',
    globals: true,
    setupFiles: './src/setupTests.js',
  },
})
