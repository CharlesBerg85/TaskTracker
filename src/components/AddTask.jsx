import TaskForm from './TaskForm'

const AddTask = ({ onAdd }) => <TaskForm onSave={onAdd} resetOnSave />

export default AddTask
