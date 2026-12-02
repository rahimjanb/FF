import { Link } from 'react-router'
import { api, qs } from '../api/client'
import type { AdminDashboard, Membership, MembershipRequestAdmin, Paged, TrainerRequest, Visit } from '../api/types'
import { Icon, type IconName } from '../components/icons'
import { Badge, ErrorBanner, PageHeader, Spinner } from '../components/ui'
import { fmtDate, fmtDateTime, fullName, visitSourceLabel } from '../lib/format'
import { useAsync } from '../lib/useAsync'

const longDate = new Intl.DateTimeFormat('ru-RU', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' })

/** «Среда, 2 декабря» for a club date (yyyy-mm-dd). */
function clubDayTitle(date: string): string {
  const text = longDate.format(new Date(`${date}T00:00:00Z`))
  return text.charAt(0).toUpperCase() + text.slice(1)
}

/** Time of an instant in club time («09:12»). */
const timeOf = (instant: string) => fmtDateTime(instant).slice(-5)

interface Overview {
  stats: AdminDashboard
  visits: Paged<Visit>
  expiring: Paged<Membership>
  membershipRequests: Paged<MembershipRequestAdmin>
  trainerRequests: Paged<TrainerRequest>
}

export function DashboardPage() {
  const { data, error, loading, reload } = useAsync<Overview>(async () => {
    const stats = await api<AdminDashboard>('/api/admin/dashboard')
    const [visits, expiring, membershipRequests, trainerRequests] = await Promise.all([
      api<Paged<Visit>>(`/api/admin/visits${qs({ from: stats.today, to: stats.today, page: 1, pageSize: 8 })}`),
      api<Paged<Membership>>(`/api/admin/memberships${qs({ status: 'ExpiringSoon', page: 1, pageSize: 6 })}`),
      api<Paged<MembershipRequestAdmin>>(`/api/admin/membership-requests${qs({ status: 'Pending', page: 1, pageSize: 4 })}`),
      api<Paged<TrainerRequest>>(`/api/admin/trainer-requests${qs({ status: 'Pending', page: 1, pageSize: 4 })}`),
    ])
    return { stats, visits, expiring, membershipRequests, trainerRequests }
  }, [])

  const d = data?.stats
  const waiting = data ? data.membershipRequests.totalCount + data.trainerRequests.totalCount : 0

  return (
    <>
      <PageHeader title="Обзор" actions={d && <span className="muted">{clubDayTitle(d.today)}</span>} />
      <ErrorBanner message={error} onRetry={reload} />
      {loading && !data ? <Spinner /> : data && d && (
        <>
          <div className="quick">
            <Link className="btn btn-primary" to="/check-in"><Icon name="scan" />Отметить вход</Link>
            <Link className="btn btn-secondary" to="/clients?new=1"><Icon name="userPlus" />Новый клиент</Link>
            <Link className="btn btn-secondary" to="/memberships"><Icon name="card" />Абонементы</Link>
          </div>

          <div className="stats">
            <Stat icon="door" label="Посещений сегодня" value={d.visitsToday} to={`/visits?from=${d.today}&to=${d.today}`} />
            <Stat icon="card" label="Активных абонементов" value={d.activeMemberships} to="/memberships?status=Active" />
            <Stat icon="alert" label="Истекают в течение 7 дней" value={d.expiringSoon} to="/memberships?status=ExpiringSoon"
              accent={d.expiringSoon > 0} />
            <Stat icon="inbox" label="Заявок ждут ответа" value={waiting} to={data.membershipRequests.totalCount > 0 ? '/requests/memberships' : '/requests'}
              accent={waiting > 0} />
          </div>
          <div className="stats secondary">
            <Stat label="Клиентов всего" value={d.totalClients} to="/clients" />
            <Stat label="Новых за месяц" value={d.newClientsThisMonth} to="/clients" />
            <Stat label="Активных тренеров" value={d.activeTrainers} to="/trainers" />
            <Stat label="Тренировок сегодня" value={d.sessionsToday} />
          </div>

          {d.totalClients === 0 && (
            <p className="muted">Данных пока нет. Начните с создания планов абонементов и добавления клиентов.</p>
          )}

          <div className="dash-grid">
            <section className="card">
              <div className="card-header">
                <h2>Сегодня в клубе</h2>
                <Link className="card-link" to={`/visits?from=${d.today}&to=${d.today}`}>Все посещения<Icon name="chevron" size={15} /></Link>
              </div>
              {data.visits.items.length === 0
                ? <p className="card-empty">Сегодня посещений ещё не было.</p>
                : (
                  <ul className="feed">
                    {data.visits.items.map(v => (
                      <li key={v.id}>
                        <span className="feed-time">{timeOf(v.visitedAt)}</span>
                        <span className="feed-main"><Link to={`/clients/${v.clientId}`}>{v.clientName}</Link></span>
                        <Badge tone={v.source === 'Manual' ? 'gray' : 'blue'}>{visitSourceLabel[v.source] ?? v.source}</Badge>
                      </li>
                    ))}
                  </ul>
                )}
            </section>

            <div className="dash-side">
              <section className="card">
                <div className="card-header">
                  <h2>Истекают скоро</h2>
                  <Link className="card-link" to="/memberships?status=ExpiringSoon">Все<Icon name="chevron" size={15} /></Link>
                </div>
                {data.expiring.items.length === 0
                  ? <p className="card-empty">В ближайшие 7 дней абонементы не заканчиваются.</p>
                  : (
                    <ul className="feed">
                      {data.expiring.items.map(m => (
                        <li key={m.id}>
                          <span className="feed-main">
                            <Link to={`/clients/${m.clientId}`}>{m.clientName}</Link>
                            <span className="feed-sub">{m.planName} · до {fmtDate(m.endDate)}</span>
                          </span>
                          <Badge tone={m.daysLeft <= 2 ? 'red' : 'orange'}>{daysLeftText(m.daysLeft)}</Badge>
                        </li>
                      ))}
                    </ul>
                  )}
              </section>

              <section className="card">
                <div className="card-header">
                  <h2>Ждут ответа</h2>
                  {waiting > 0 && <Badge tone="orange">{waiting}</Badge>}
                </div>
                {waiting === 0
                  ? <p className="card-empty">Новых заявок нет.</p>
                  : (
                    <ul className="feed">
                      {data.membershipRequests.items.map(r => (
                        <li key={r.request.id}>
                          <span className="feed-main">
                            <Link to={`/clients/${r.request.client.id}`}>{fullName(r.request.client)}</Link>
                            <span className="feed-sub">Абонемент · {r.request.plan.name}</span>
                          </span>
                          <Link className="card-link" to="/requests/memberships">Открыть</Link>
                        </li>
                      ))}
                      {data.trainerRequests.items.map(r => (
                        <li key={r.id}>
                          <span className="feed-main">
                            <Link to={`/clients/${r.client.id}`}>{fullName(r.client)}</Link>
                            <span className="feed-sub">Тренер · {fullName(r.trainer)}</span>
                          </span>
                          <Link className="card-link" to="/requests">Открыть</Link>
                        </li>
                      ))}
                    </ul>
                  )}
              </section>
            </div>
          </div>
        </>
      )}
    </>
  )
}

function daysLeftText(days: number): string {
  if (days <= 0) return 'сегодня'
  if (days === 1) return '1 день'
  const mod10 = days % 10, mod100 = days % 100
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return `${days} дня`
  return `${days} дней`
}

function Stat({ label, value, to, accent, icon }: { label: string; value: number; to?: string; accent?: boolean; icon?: IconName }) {
  const body = (
    <>
      {icon
        ? (
          <div className="stat-top">
            <div className={`stat-value ${accent ? 'accent' : ''}`}>{value}</div>
            <span className={`stat-icon ${accent ? 'warn' : ''}`}><Icon name={icon} /></span>
          </div>
        )
        : <div className={`stat-value ${accent ? 'accent' : ''}`}>{value}</div>}
      <div className="stat-label">{label}</div>
    </>
  )
  return to ? <Link className="stat" to={to}>{body}</Link> : <div className="stat">{body}</div>
}
