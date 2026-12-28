// A due date is stored as an ISO 8601 string in local wall-clock time:
// 'YYYY-MM-DD' when only the day matters, 'YYYY-MM-DDTHH:mm' with a time.
// No date is the empty string. The strings sort in date order as plain text.

const DUE_PATTERN = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?$/

const pad = (number) => String(number).padStart(2, '0')

// The local calendar day of a Date, as 'YYYY-MM-DD'.
export const toDateKey = (date) =>
  `${String(date.getFullYear()).padStart(4, '0')}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`

// Splits a due string into numbers, or returns null when it is not a real
// date and time (wrong shape, February 30th, 25:00).
const parseDue = (due) => {
  if (typeof due !== 'string') return null
  const match = DUE_PATTERN.exec(due)
  if (!match) return null

  const [year, month, day] = match.slice(1, 4).map(Number)
  const hasTime = match[4] !== undefined
  const hours = hasTime ? Number(match[4]) : 0
  const minutes = hasTime ? Number(match[5]) : 0

  // Date.UTC rolls impossible dates over (Feb 30 becomes Mar 2), so a date
  // that comes back changed was not real. setUTCFullYear keeps years below
  // 100 from being read as 19xx.
  const check = new Date(Date.UTC(2000, month - 1, day))
  check.setUTCFullYear(year)
  if (check.getUTCMonth() !== month - 1 || check.getUTCDate() !== day) {
    return null
  }
  if (hours > 23 || minutes > 59) return null

  return { year, month, day, hasTime, hours, minutes, dayNumber: check.getTime() / 86400000 }
}

export const isDue = (value) => parseDue(value) !== null

// 'YYYY-MM-DD' for the day `days` after the day in `dateKey`.
export const addDays = (dateKey, days) => {
  const parsed = parseDue(dateKey)
  if (!parsed) return ''
  return new Date((parsed.dayNumber + days) * 86400000)
    .toISOString()
    .slice(0, 10)
}

// The quick picks of the form, as days from today.
export const QUICK_PICKS = [
  { label: 'Today', days: 0 },
  { label: 'Tomorrow', days: 1 },
  { label: 'Next week', days: 7 },
]

// Joins the values of a date input and a time input into a due string.
// The time is optional; a time without a date is no due date.
export const buildDue = (date, time = '') => {
  if (!date) return ''
  const due = time ? `${date}T${time.slice(0, 5)}` : date
  return isDue(due) ? due : ''
}

// The opposite of buildDue: the values for a date input and a time input.
export const splitDue = (due) =>
  isDue(due) ? { date: due.slice(0, 10), time: due.slice(11) } : { date: '', time: '' }

// The groups of the task list, in the order they are shown.
export const DUE_GROUPS = [
  { key: 'overdue', label: 'Overdue' },
  { key: 'today', label: 'Today' },
  { key: 'upcoming', label: 'Upcoming' },
  { key: 'none', label: 'No date' },
]

// Which group a due string belongs to. It goes by the day, not the time: a
// task due at 8:00 this morning stays under Today until midnight. `today` is
// the current day as 'YYYY-MM-DD'.
export const dueGroup = (due, today = toDateKey(new Date())) => {
  if (!isDue(due)) return 'none'
  const day = due.slice(0, 10)
  if (day < today) return 'overdue'
  return day === today ? 'today' : 'upcoming'
}

// Sorts tasks into the groups above, soonest first inside each group. Tasks
// with the same due date, and those without one, keep the order they came in.
// Tasks with only the old free-text `day` have no due date. Empty groups are
// left out.
export const groupByDue = (tasks, today = toDateKey(new Date())) => {
  const byGroup = new Map(DUE_GROUPS.map((group) => [group.key, []]))
  for (const task of tasks) byGroup.get(dueGroup(task.due, today)).push(task)

  return DUE_GROUPS.map((group) => {
    const members = byGroup.get(group.key)
    if (group.key !== 'none') {
      // Array.prototype.sort is stable, so ties keep their order.
      members.sort((a, b) => (a.due < b.due ? -1 : a.due > b.due ? 1 : 0))
    }
    return { ...group, tasks: members }
  }).filter((group) => group.tasks.length > 0)
}

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
const MONTHS = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
]

const formatTime = (hours, minutes) =>
  `${hours % 12 || 12}:${pad(minutes)} ${hours < 12 ? 'AM' : 'PM'}`

// A due string in a friendly form: 'Today 3:00 PM', 'Tomorrow', 'Mon, Jan 4'.
// `today` is the current day as 'YYYY-MM-DD'. The year is added only when the
// date is more than about six months away. Returns '' for no or a bad date.
export const formatDue = (due, today = toDateKey(new Date())) => {
  const parsed = parseDue(due)
  if (!parsed) return ''

  const todayNumber = parseDue(today)?.dayNumber ?? parsed.dayNumber
  const daysAway = parsed.dayNumber - todayNumber

  let day
  if (daysAway === 0) day = 'Today'
  else if (daysAway === 1) day = 'Tomorrow'
  else if (daysAway === -1) day = 'Yesterday'
  else {
    // 1970-01-01, day number 0, was a Thursday.
    const weekday = WEEKDAYS[(((parsed.dayNumber + 4) % 7) + 7) % 7]
    day = `${weekday}, ${MONTHS[parsed.month - 1]} ${parsed.day}`
    if (Math.abs(daysAway) > 183) day += `, ${parsed.year}`
  }

  return parsed.hasTime
    ? `${day} ${formatTime(parsed.hours, parsed.minutes)}`
    : day
}
