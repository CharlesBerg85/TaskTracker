import Task from './Task'
import { useToday } from '../useToday'

const Tasks = ({ tasks, onDelete, onToggle }) => {
  const today = useToday()

  return (
    <>
      {tasks.map((task) => (
        <Task
          key={task.id}
          task={task}
          today={today}
          onDelete={onDelete}
          onToggle={onToggle}
        />
      ))}
    </>
  )
}

export default Tasks
