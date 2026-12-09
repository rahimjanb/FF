import { useState, type FormEvent } from 'react'
import { api, qs } from '../api/client'
import type {
  Paged, SmsBroadcastResult, SmsEvent, SmsMessage, SmsProviderTemplate, SmsSettings, SmsStatus, SmsTemplate,
} from '../api/types'
import { Badge, Button, DataState, ErrorBanner, Field, Modal, Pagination, Table } from '../components/ui'
import { displayPhone, fmtDateTime } from '../lib/format'
import { errorMessage, useAsync } from '../lib/useAsync'
import { providerTemplateStatus, smsCategoryLabel, smsError, smsEventLabel, smsStatusLabel, smsStatusTone } from './smsLabels'

// ---- Templates ----

/** Texts per event in Russian and Uzbek. Eskiz sends only texts that passed its moderation, so each one is marked here. */
export function SmsTemplates() {
  const { data, error, loading, reload } = useAsync(() => api<SmsTemplate[]>('/api/admin/sms/templates'), [])
  const [editing, setEditing] = useState<SmsTemplate | null>(null)
  const [showProvider, setShowProvider] = useState(false)
  const events = data ? [...new Set(data.map(t => t.event))].filter(e => e !== 'Test') : []
  const pending = data?.filter(t => !t.isApproved && t.event !== 'Test').length ?? 0

  return (
    <section className="card" aria-label="Шаблоны SMS" data-testid="sms-templates">
      <div className="card-header">
        <div>
          <h2>Шаблоны SMS</h2>
          <div className="muted small">
            Eskiz доставляет только тексты, прошедшие модерацию. Подайте текст в кабинете Eskiz (раздел «Шаблоны»), дождитесь статуса
            «Сервисный» (для рассылки — «Рекламный») и отметьте здесь «Утверждён в Eskiz». Неутверждённые тексты не отправляются.
          </div>
        </div>
        <Button variant="secondary" onClick={() => setShowProvider(true)}>Шаблоны в кабинете Eskiz</Button>
      </div>
      {pending > 0 && <div className="banner banner-warning">Не утверждено текстов: {pending}. Такие SMS записываются в историю как «Не отправлено».</div>}
      <DataState loading={loading} error={error} empty={false} onRetry={reload}>
        <Table>
          <thead><tr><th>Событие</th><th>Язык</th><th>Пример текста</th><th>Длина</th><th>Eskiz</th><th /></tr></thead>
          <tbody>
            {events.map(ev => data!.filter(t => t.event === ev).map((t, i) => (
              <tr key={`${t.event}-${t.language}`} data-testid={`sms-template-${t.event}-${t.language}`}>
                <td>{i === 0 ? <><b>{smsEventLabel[t.event]}</b><div className="muted small">{smsCategoryLabel[t.category]}</div></> : null}</td>
                <td>{t.language === 'uz' ? 'UZ' : 'RU'}</td>
                <td className="wrap small">{t.sample}</td>
                <td className="small">{t.length} симв. · {t.parts} SMS{t.unicode ? '' : ' · латиница'}</td>
                <td>{t.isApproved ? <Badge tone="green">Утверждён</Badge> : <Badge tone="orange">Не утверждён</Badge>}</td>
                <td><Button variant="ghost" onClick={() => setEditing(t)}>Изменить</Button></td>
              </tr>
            )))}
          </tbody>
        </Table>
      </DataState>
      {editing && <TemplateModal template={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); reload() }} />}
      {showProvider && <ProviderTemplatesModal onClose={() => setShowProvider(false)} />}
    </section>
  )
}

function TemplateModal({ template, onClose, onSaved }: { template: SmsTemplate; onClose(): void; onSaved(): void }) {
  const [text, setText] = useState(template.text)
  const [approved, setApproved] = useState(template.isApproved)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const unicode = /[^\x20-\x7E\n£$¥èéùìòÇØøÅåÆæßÉÄÖÑÜ§¿äöñüà]/.test(text)

  function change(next: string) {
    setText(next)
    // An approval is for one exact text: an edited text has to pass moderation again.
    if (next !== template.text) setApproved(false)
  }

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null)
    try {
      await api(`/api/admin/sms/templates/${template.event}/${template.language}`, {
        method: 'PUT', body: { text, isApproved: approved, version: template.version },
      })
      onSaved()
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title={`${smsEventLabel[template.event]} · ${template.language === 'uz' ? 'узбекский' : 'русский'}`} onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        <Field label="Текст" hint={`${text.length} символов · ${unicode ? 'кириллица или особые знаки: 70 символов в одной SMS' : 'латиница: 160 символов в одной SMS'}`}>
          <textarea value={text} onChange={e => change(e.target.value)} rows={4} maxLength={1000} required data-testid="sms-template-text" />
        </Field>
        <div className="muted small">
          Переменные: {template.variables.map(v => (
            <button key={v} type="button" className="link-btn" onClick={() => change(`${text}{${v}}`)}>{`{${v}}`}</button>
          )).reduce<React.ReactNode[]>((acc, el, i) => (i ? [...acc, ' ', el] : [el]), [])}
        </div>
        <label className="check">
          <input type="checkbox" checked={approved} onChange={e => setApproved(e.target.checked)} data-testid="sms-template-approved" />
          Утверждён в Eskiz — этот текст прошёл модерацию
        </label>
        <div className="form-actions">
          <Button type="button" variant="ghost" disabled={text === template.defaultText} onClick={() => change(template.defaultText)}>
            Текст по умолчанию
          </Button>
          <Button type="button" variant="secondary" onClick={onClose}>Отмена</Button>
          <Button type="submit" disabled={busy} data-testid="sms-template-save">Сохранить</Button>
        </div>
      </form>
    </Modal>
  )
}

function ProviderTemplatesModal({ onClose }: { onClose(): void }) {
  const { data, error, loading, reload } = useAsync(() => api<SmsProviderTemplate[]>('/api/admin/sms/provider-templates'), [])
  return (
    <Modal title="Шаблоны в кабинете Eskiz" onClose={onClose}>
      <DataState loading={loading} error={error} empty={!!data && data.length === 0} onRetry={reload}>
        <table className="table compact">
          <tbody>
            {data?.map(t => {
              const s = providerTemplateStatus[t.status] ?? { label: t.status, tone: 'gray' as const }
              return <tr key={t.id}><td className="wrap small">{t.text}</td><td><Badge tone={s.tone}>{s.label}</Badge></td></tr>
            })}
          </tbody>
        </table>
      </DataState>
    </Modal>
  )
}

// ---- History ----

const statuses: SmsStatus[] = ['Queued', 'Sent', 'Delivered', 'Failed', 'Unknown', 'Cancelled', 'Expired']

/** All SMS, newest first, with filters; a message accepted by Eskiz can be asked about its delivery. */
export function SmsHistory({ userId, compact }: { userId?: string; compact?: boolean }) {
  const [filters, setFilters] = useState({ channel: '', status: '', event: '', phone: '', from: '', to: '' })
  const [page, setPage] = useState(1)
  const [nonce, setNonce] = useState(0)
  const { data, error, loading, reload } = useAsync(() => api<Paged<SmsMessage>>(`/api/admin/sms/messages${qs({
    channel: filters.channel || null, status: filters.status || null, event: filters.event || null, phone: filters.phone || null,
    from: filters.from || null,
    to: filters.to || null, userId: userId ?? null, page, pageSize: compact ? 5 : 20,
  })}`), [filters, page, userId, nonce])
  const [refreshing, setRefreshing] = useState<string | null>(null)
  const set = (k: keyof typeof filters, v: string) => { setFilters(f => ({ ...f, [k]: v })); setPage(1) }

  async function refresh(id: string) {
    setRefreshing(id)
    try { await api(`/api/admin/sms/messages/${id}?refresh=true`); setNonce(n => n + 1) }
    catch (err) { window.alert(errorMessage(err)) } finally { setRefreshing(null) }
  }

  // On the client page a plain list: the page's tables (memberships, visits) stay the only table rows there.
  if (compact) {
    return (
      <DataState loading={loading && !data} error={error} empty={!!data && data.items.length === 0} onRetry={reload}>
        <ul className="list sms-list">
          {data?.items.map(m => (
            <li key={m.id} data-testid="sms-row">
              <div className="small muted">{fmtDateTime(m.createdAt)} · {smsEventLabel[m.event]}{m.channel === 'Telegram' ? ' · Telegram' : ''}</div>
              <div className="small">{m.text}</div>
              <div><Badge tone={smsStatusTone[m.status]}>{smsStatusLabel[m.status]}</Badge>
                {smsError(m.errorCode, m.error, m.channel) && <span className="small field-error"> {smsError(m.errorCode, m.error, m.channel)}</span>}</div>
            </li>
          ))}
        </ul>
      </DataState>
    )
  }

  const table = (
    <DataState loading={loading && !data} error={error} empty={!!data && data.items.length === 0} onRetry={reload}>
      <Table>
        <thead><tr><th>Время</th><th>Кому</th><th>Событие</th><th>Текст</th><th>Статус</th></tr></thead>
        <tbody>
          {data?.items.map(m => (
            <tr key={m.id} data-testid="sms-row">
              <td className="small">{fmtDateTime(m.createdAt)}</td>
              <td className="small">{displayPhone(m.phone)}{m.userName && <div className="muted">{m.userName}</div>}</td>
              <td className="small">{smsEventLabel[m.event]}
                {m.channel === 'Telegram' && <div><Badge tone="blue">Telegram</Badge></div>}</td>
              <td className="wrap small">{m.text}<div className="muted">
                {m.channel === 'Telegram' ? 'Telegram Gateway' : `${m.parts} SMS`}{m.language === 'uz' ? ' · UZ' : ''}{m.attempts > 1 ? ` · попыток: ${m.attempts}` : ''}</div></td>
              <td>
                <Badge tone={smsStatusTone[m.status]}>{smsStatusLabel[m.status]}</Badge>
                {smsError(m.errorCode, m.error, m.channel) && <div className="small field-error">{smsError(m.errorCode, m.error, m.channel)}</div>}
                {m.status === 'Queued' && m.nextAttemptAt !== m.createdAt && <div className="muted small">отправка {fmtDateTime(m.nextAttemptAt)}</div>}
                {m.status === 'Sent' && (
                  <Button variant="ghost" disabled={refreshing === m.id} onClick={() => refresh(m.id)}>
                    {refreshing === m.id ? 'Запрос…' : 'Узнать статус'}
                  </Button>
                )}
              </td>
            </tr>
          ))}
        </tbody>
      </Table>
      {data && <Pagination page={data.page} totalPages={data.totalPages} totalCount={data.totalCount} onChange={setPage} />}
    </DataState>
  )
  return (
    <section className="card" aria-label="История SMS" data-testid="sms-history">
      <div className="card-header"><h2>История SMS</h2></div>
      <div className="filters">
        <select value={filters.channel} onChange={e => set('channel', e.target.value)} aria-label="Канал" data-testid="sms-history-channel">
          <option value="">SMS и Telegram</option>
          <option value="Sms">Только SMS</option>
          <option value="Telegram">Только Telegram</option>
        </select>
        <select value={filters.status} onChange={e => set('status', e.target.value)} aria-label="Статус">
          <option value="">Все статусы</option>
          {statuses.map(s => <option key={s} value={s}>{smsStatusLabel[s]}</option>)}
        </select>
        <select value={filters.event} onChange={e => set('event', e.target.value)} aria-label="Событие">
          <option value="">Все события</option>
          {(Object.keys(smsEventLabel) as SmsEvent[]).map(ev => <option key={ev} value={ev}>{smsEventLabel[ev]}</option>)}
        </select>
        <input value={filters.phone} onChange={e => set('phone', e.target.value)} placeholder="Номер телефона" aria-label="Номер телефона" />
        <input type="date" value={filters.from} onChange={e => set('from', e.target.value)} aria-label="С" />
        <input type="date" value={filters.to} onChange={e => set('to', e.target.value)} aria-label="По" />
      </div>
      {table}
    </section>
  )
}

// ---- Mailing ----

/** Promotional SMS only to clients who agreed to them in the app; limited in size and to one a day. */
export function SmsBroadcast({ settings }: { settings: SmsSettings }) {
  const [text, setText] = useState('')
  const [count, setCount] = useState<SmsBroadcastResult | null>(null)
  const [result, setResult] = useState<SmsBroadcastResult | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const marketing = settings.events.find(e => e.event === 'Marketing')

  async function run(dryRun: boolean) {
    setBusy(true); setError(null)
    try {
      const r = await api<SmsBroadcastResult>('/api/admin/sms/broadcast', { method: 'POST', body: { text, dryRun } })
      if (dryRun) setCount(r)
      else setResult(r)
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  async function submit(e: FormEvent) {
    e.preventDefault()
    if (!count) return run(true)
    if (!window.confirm(`Отправить рекламное SMS ${count.recipients} клиентам? Сообщения оплачиваются с баланса Eskiz.`)) return
    await run(false)
  }

  return (
    <section className="card" aria-label="Рекламная рассылка" data-testid="sms-broadcast">
      <div className="card-header">
        <div>
          <h2>Рекламная рассылка</h2>
          <div className="muted small">
            Только клиентам, которые сами включили рекламные SMS в приложении (Профиль → SMS-уведомления); отказаться можно в любой
            момент. Не больше одной рассылки в сутки, действуют тихие часы и дневной лимит. Текст должен быть утверждён в Eskiz как
            рекламный.
          </div>
        </div>
      </div>
      {!settings.isActive && <ErrorBanner message="SMS выключены — рассылка недоступна." />}
      {marketing && !marketing.enabled && <ErrorBanner message="Рекламные SMS выключены во вкладке «Уведомления»." />}
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        <Field label="Текст акции" hint="В SMS добавится «Fitness Formula:» в начале и подсказка, как отписаться.">
          <textarea value={text} rows={3} maxLength={300} required data-testid="sms-broadcast-text"
            onChange={e => { setText(e.target.value); setCount(null); setResult(null) }} />
        </Field>
        {count && <p>Получателей: <b>{count.recipients}</b> (не больше {count.maxRecipients} за раз).</p>}
        {result && <div className="banner banner-success">Поставлено в очередь: {result.queued} из {result.recipients}.</div>}
        <div className="form-actions">
          <Button type="submit" disabled={busy || !settings.isActive || !text.trim() || !!result} data-testid="sms-broadcast-send">
            {count ? 'Отправить' : 'Посчитать получателей'}
          </Button>
        </div>
      </form>
    </section>
  )
}

// ---- One client ----

/** On the client's page: a message from the club and the client's last SMS. */
export function ClientSmsCard({ clientId, userId }: { clientId: string; userId: string }) {
  const [open, setOpen] = useState(false)
  const [version, setVersion] = useState(0)
  return (
    <section className="card" aria-label="SMS клиенту">
      <div className="card-header">
        <h2>SMS</h2>
        <Button variant="secondary" onClick={() => setOpen(true)} data-testid="client-sms-open">Отправить SMS</Button>
      </div>
      <SmsHistory key={version} userId={userId} compact />
      {open && <ClientSmsModal clientId={clientId} onClose={() => setOpen(false)} onSent={() => { setOpen(false); setVersion(v => v + 1) }} />}
    </section>
  )
}

function ClientSmsModal({ clientId, onClose, onSent }: { clientId: string; onClose(): void; onSent(): void }) {
  const [text, setText] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  async function submit(e: FormEvent) {
    e.preventDefault()
    setBusy(true); setError(null)
    try {
      await api(`/api/admin/clients/${clientId}/sms`, { method: 'POST', body: { text } })
      onSent()
    } catch (err) { setError(errorMessage(err)) } finally { setBusy(false) }
  }

  return (
    <Modal title="SMS клиенту" onClose={onClose}>
      <form className="form" onSubmit={submit}>
        <ErrorBanner message={error} />
        <Field label="Текст" hint="Уйдёт как «Fitness Formula: …» на языке клиента. Eskiz доставит текст, только если шаблон «Сообщение от клуба» утверждён.">
          <textarea value={text} onChange={e => setText(e.target.value)} rows={3} maxLength={300} required autoFocus data-testid="client-sms-text" />
        </Field>
        <div className="form-actions">
          <Button type="button" variant="secondary" onClick={onClose}>Отмена</Button>
          <Button type="submit" disabled={busy || !text.trim()} data-testid="client-sms-send">Отправить</Button>
        </div>
      </form>
    </Modal>
  )
}
