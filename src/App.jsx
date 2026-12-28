import { useEffect, useState } from 'react'
import {
  BrowserRouter as Router,
  Navigate,
  Route,
  Routes,
} from 'react-router-dom'
import Header from './components/Header'
import Footer from './components/Footer'
import Tasks from './components/Tasks'
import AddTask from './components/AddTask'
import About from './components/About'
import {
  createTaskId,
  loadTasks,
  saveTasks,
  subscribeToTasks,
} from './storage'

const App = () => {
  const [showAddTask, setShowAddTask] = useState(false)
  const [tasks, setTasks] = useState(loadTasks)

  // Pick up changes made in another tab.
  useEffect(() => subscribeToTasks(setTasks), [])

  // Every change goes to state and to localStorage together.
  const commitTasks = (nextTasks) => {
    setTasks(nextTasks)
    saveTasks(nextTasks)
  }

  // Add Task
  const addTask = (task) => {
    commitTasks([...tasks, { ...task, id: createTaskId() }])
  }

  // Delete Task
  const deleteTask = (id) => {
    commitTasks(tasks.filter((task) => task.id !== id))
  }

  // Toggle Reminder
  const toggleReminder = (id) => {
    commitTasks(
      tasks.map((task) =>
        task.id === id ? { ...task, reminder: !task.reminder } : task
      )
    )
  }

  return (
    <Router>
      <div className='container'>
        <Header
          onAdd={() => setShowAddTask(!showAddTask)}
          showAdd={showAddTask}
        />
        <Routes>
          <Route
            path='/'
            element={
              <>
                {showAddTask && <AddTask onAdd={addTask} />}
                {tasks.length > 0 ? (
                  <Tasks
                    tasks={tasks}
                    onDelete={deleteTask}
                    onToggle={toggleReminder}
                  />
                ) : (
                  <p className='empty'>No tasks yet. Use Add to make one.</p>
                )}
              </>
            }
          />
          <Route path='/about' element={<About />} />
          <Route path='*' element={<Navigate to='/' replace />} />
        </Routes>
        <Footer />
      </div>
    </Router>
  )
}

export default App
