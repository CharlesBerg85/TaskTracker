import Task from './Task'
import { groupByDue } from '../dueDate'
import { useToday } from '../useToday'

// The active tasks are shown by due date, under a heading per group. The done
// tasks are one plain list: "overdue" means nothing once a task is done.
const Tasks = ({ tasks, grouped = true, editingId = null, ...handlers }) => {
  const today = useToday()

  const row = (task) => (
    <Task
      key={task.id}
      task={task}
      today={today}
      editing={task.id === editingId}
      {...handlers}
    />
  )

  if (!grouped) return <>{tasks.map(row)}</>

  return (
    <>
      {groupByDue(tasks, today).map((group) => (
        <section key={group.key} aria-labelledby={`group-${group.key}`}>
          <h2 id={`group-${group.key}`} className='group-title'>
            {group.label}
          </h2>
          {group.tasks.map(row)}
        </section>
      ))}
    </>
  )
}

export default Tasks
