import { useEffect, useRef, useState } from 'react'

// How long a message stays up, in milliseconds.
export const TOAST_MS = 8000

// One message. It is mounted afresh for every new toast (see the key below),
// so its clock and its hover and focus state always start clean.
const ToastMessage = ({ toast, onUndo, onExpire }) => {
  const [hovered, setHovered] = useState(false)
  const [focused, setFocused] = useState(false)
  const message = useRef(null)
  const held = hovered || focused

  // A message that can be undone takes the keyboard focus: the deleted row
  // took the focus with it, and from here one Tab reaches Undo. The focus goes
  // to the message, not to the button, so a second Enter does not undo by
  // accident. The message is fixed to the bottom of the window, so the page
  // must not scroll to it.
  useEffect(() => {
    if (toast.canUndo) message.current?.focus({ preventScroll: true })
  }, [toast.canUndo])

  // The parent passes a new onExpire on every render; that must not restart
  // the clock, so the timer reads the latest one from a ref.
  const expire = useRef(onExpire)
  useEffect(() => {
    expire.current = onExpire
  })

  // The clock stops while the pointer is over the message or the focus is on
  // Undo, and starts again from the top afterwards.
  useEffect(() => {
    if (held) return undefined
    const timer = setTimeout(() => expire.current(toast.id), TOAST_MS)
    return () => clearTimeout(timer)
  }, [toast.id, held])

  return (
    <div
      ref={message}
      className='toast'
      tabIndex={-1}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
    >
      <span>{toast.message}</span>
      {toast.canUndo && (
        <button
          type='button'
          className='toast-undo'
          onClick={() => onUndo(toast.id)}
          onFocus={() => setFocused(true)}
          onBlur={() => setFocused(false)}
        >
          Undo
        </button>
      )}
    </div>
  )
}

// A short-lived message with an optional Undo button, shown after a delete.
// The region is a live region that is always on the page, so screen readers
// announce each message as it arrives.
const UndoToast = ({ toast = null, onUndo, onExpire }) => (
  <div className='toast-region' role='status' aria-live='polite'>
    {toast && (
      <ToastMessage
        key={toast.id}
        toast={toast}
        onUndo={onUndo}
        onExpire={onExpire}
      />
    )}
  </div>
)

export default UndoToast
