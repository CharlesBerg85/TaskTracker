import { useEffect, useState } from 'react'
import { toDateKey } from './dueDate'

// Today as 'YYYY-MM-DD', kept current while the page stays open, so "Today"
// and "Tomorrow" do not go stale overnight. It is checked again just after
// midnight and whenever the tab comes back into view (timers do not run
// reliably while a laptop sleeps or a tab is in the background).
export const useToday = () => {
  const [today, setToday] = useState(() => toDateKey(new Date()))

  useEffect(() => {
    let timer

    const schedule = () => {
      const now = new Date()
      const midnight = new Date(
        now.getFullYear(),
        now.getMonth(),
        now.getDate() + 1
      )
      timer = setTimeout(refresh, midnight - now + 1000)
    }
    const refresh = () => {
      clearTimeout(timer)
      setToday(toDateKey(new Date()))
      schedule()
    }
    const onVisible = () => {
      if (document.visibilityState === 'visible') refresh()
    }

    schedule()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      clearTimeout(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [])

  return today
}
