import type { AuthResponse } from './types'

const BASE = (import.meta.env.VITE_API_URL as string | undefined) ?? ''
const REFRESH_KEY = 'ff.admin.refresh'

/** Error in the backend's ProblemDetails format. `fields` holds per-field validation messages. */
export class ApiError extends Error {
  status: number
  code: string
  fields: Record<string, string[]>
  constructor(status: number, code: string, message: string, fields: Record<string, string[]> = {}) {
    super(message)
    this.status = status
    this.code = code
    this.fields = fields
  }
}

// Access token lives only in memory. The refresh token is kept in sessionStorage, so it is gone when the tab closes.
let accessToken: string | null = null
let refreshing: Promise<RefreshOutcome> | null = null
let onSessionEnd: () => void = () => {}

/**
 * Anonymous auth endpoints: a 401 there is the answer itself (wrong password, dead refresh token), not an expired
 * access token. Every other call, including /api/auth/me and change-password, refreshes the token on 401.
 */
const anonymousPaths = ['/api/auth/login', '/api/auth/register', '/api/auth/refresh', '/api/auth/logout']

/** ok: new tokens; rejected: the session is over; unavailable: network error, 429 or 5xx — the session is still valid. */
type RefreshOutcome = 'ok' | 'rejected' | 'unavailable'

const networkError = () => new ApiError(0, 'network', 'Сервер недоступен. Проверьте подключение.')

export const session = {
  set(auth: AuthResponse) {
    accessToken = auth.accessToken
    sessionStorage.setItem(REFRESH_KEY, auth.refreshToken)
  },
  clear() {
    accessToken = null
    sessionStorage.removeItem(REFRESH_KEY)
  },
  refreshToken: () => sessionStorage.getItem(REFRESH_KEY),
  onEnd(cb: () => void) { onSessionEnd = cb },
}

async function parseError(res: Response): Promise<ApiError> {
  let body: { title?: string; code?: string; errors?: Record<string, string[]> } = {}
  try { body = await res.json() } catch { /* empty body */ }
  return new ApiError(res.status, body.code ?? 'error', body.title ?? `Ошибка ${res.status}`, body.errors ?? {})
}

/** Rotates the refresh token. Concurrent callers share one request. */
function refreshTokens(): Promise<RefreshOutcome> {
  const token = session.refreshToken()
  if (!token) return Promise.resolve('rejected')
  refreshing ??= (async (): Promise<RefreshOutcome> => {
    try {
      const res = await fetch(`${BASE}/api/auth/refresh`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ refreshToken: token }),
      })
      if (res.ok) { session.set(await res.json()); return 'ok' }
      // Only a definite "no" ends the session; a busy (429) or failing server must not sign the administrator out.
      if (res.status === 400 || res.status === 401) { session.clear(); return 'rejected' }
      return 'unavailable'
    } catch {
      return 'unavailable'
    } finally {
      refreshing = null
    }
  })()
  return refreshing
}

export async function refreshSession(): Promise<boolean> {
  return (await refreshTokens()) === 'ok'
}

/** Signs out a session that the panel must not keep (e.g. a trainer who tried to sign in), without storing it. */
export async function revokeSession(auth: Pick<AuthResponse, 'accessToken' | 'refreshToken'>): Promise<void> {
  try {
    await fetch(`${BASE}/api/auth/logout`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${auth.accessToken}` },
      body: JSON.stringify({ refreshToken: auth.refreshToken }),
    })
  } catch { /* the session expires by itself */ }
}

/** Sends an authorised request; on 401 refreshes the session once and repeats. Throws ApiError for non-2xx answers. */
async function request(path: string, init: { method?: string; body?: unknown } = {}): Promise<Response> {
  // FormData (file uploads) is sent as multipart; the browser sets its Content-Type with the boundary.
  const isForm = init.body instanceof FormData
  const send = () => fetch(`${BASE}${path}`, {
    method: init.method ?? 'GET',
    headers: {
      ...(init.body !== undefined && !isForm ? { 'Content-Type': 'application/json' } : {}),
      ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
    },
    body: isForm ? (init.body as FormData) : init.body !== undefined ? JSON.stringify(init.body) : undefined,
  })

  let res: Response
  try {
    res = await send()
  } catch {
    throw networkError()
  }
  if (res.status === 401 && !anonymousPaths.includes(path)) {
    const outcome = await refreshTokens()
    if (outcome === 'unavailable') throw networkError()
    if (outcome === 'ok') {
      try { res = await send() } catch { throw networkError() }
    } else { session.clear(); onSessionEnd() }
  }
  if (!res.ok) throw await parseError(res)
  return res
}

export async function api<T>(path: string, init: { method?: string; body?: unknown } = {}): Promise<T> {
  const res = await request(path, init)
  if (res.status === 204) return undefined as T
  return res.json() as Promise<T>
}

/** A file that needs the bearer token (e.g. a client's face photo), for use with URL.createObjectURL. */
export async function apiBlob(path: string): Promise<Blob> {
  return (await request(path)).blob()
}

export function qs(params: Record<string, string | number | boolean | null | undefined>): string {
  const p = new URLSearchParams()
  for (const [k, v] of Object.entries(params)) if (v !== undefined && v !== null && v !== '') p.set(k, String(v))
  const s = p.toString()
  return s ? `?${s}` : ''
}

/** Absolute URL of a file served by the API (e.g. a trainer photo URL from a DTO). */
export const apiUrl = (path: string) => `${BASE}${path}`

/** Full address of an API path as seen from outside, e.g. for a device that posts events to the server. */
export const absoluteApiUrl = (path: string) => new URL(`${BASE}${path}`, window.location.origin).toString()
