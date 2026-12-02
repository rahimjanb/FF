import { useState, type FormEvent } from 'react'
import { Navigate, useLocation } from 'react-router'
import { useAuth } from '../auth/AuthContext'
import { Button, ErrorBanner, Field } from '../components/ui'
import { errorMessage, fieldErrors } from '../lib/useAsync'

/** The page to open after signing in: the one the administrator was sent away from, if it is a page of the panel. */
function returnPath(state: unknown): string {
  const from = (state as { from?: unknown } | null)?.from
  return typeof from === 'string' && from.startsWith('/') && !from.startsWith('//') && !from.startsWith('/login') ? from : '/'
}

export function LoginPage() {
  const { user, login } = useAuth()
  const location = useLocation()
  const [phone, setPhone] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [phoneError, setPhoneError] = useState<string | undefined>()
  const [busy, setBusy] = useState(false)

  if (user) return <Navigate to={returnPath(location.state)} replace />

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true)
    setError(null)
    setPhoneError(undefined)
    try { await login(phone, password) } catch (err) {
      const fields = fieldErrors(err)
      // A malformed number is a typo in the form, not wrong credentials: say so under the field.
      if (fields.phone) setPhoneError(fields.phone)
      else setError(errorMessage(err))
    } finally { setBusy(false) }
  }

  return (
    <div className="login">
      <div className="login-inner">
        <img src="/ff-logo-white.png" alt="Fitness Formula" className="login-logo" />
        <form className="login-card" onSubmit={submit}>
        <div>
          <h1>Вход в панель</h1>
          <p className="muted" style={{ margin: '4px 0 0' }}>Для администраторов клуба</p>
        </div>
        <ErrorBanner message={error} />
        <Field label="Номер телефона" error={phoneError}>
          <input value={phone} onChange={e => setPhone(e.target.value)} placeholder="+998 90 123 45 67" autoComplete="username" required />
        </Field>
        <Field label="Пароль">
          <input type="password" value={password} onChange={e => setPassword(e.target.value)} autoComplete="current-password" required />
        </Field>
        <Button type="submit" disabled={busy}>{busy ? 'Вход…' : 'Войти'}</Button>
        </form>
      </div>
    </div>
  )
}
