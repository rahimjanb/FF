import { Link, useSearchParams } from 'react-router'
import { api, qs } from '../api/client'
import type { Paged, Visit, VisitSource } from '../api/types'
import { Button, DataState, Field, PageHeader, Pagination } from '../components/ui'
import { fmtDateTime, todayInClub, visitSourceLabel } from '../lib/format'
import { useAsync } from '../lib/useAsync'

const sources: VisitSource[] = ['QrScan', 'FaceTerminal', 'Manual']

/**
 * All visits, newest first. Filters live in the address (`?from=…&to=…&source=…`), so «Посещений сегодня» on the
 * overview opens today's list and a filtered list can be bookmarked. Days are club days (Tashkent), as in reports.
 */
export function VisitsPage() {
  const [params, setParams] = useSearchParams()
  const from = params.get('from') ?? ''
  const to = params.get('to') ?? ''
  const source = (params.get('source') ?? '') as VisitSource | ''
  const page = Math.max(1, Number(params.get('page')) || 1)
  const { data, error, loading, reload } = useAsync(
    () => api<Paged<Visit>>(`/api/admin/visits${qs({ from, to, source, page, pageSize: 30 })}`), [from, to, source, page])

  /** Changes filters and goes back to the first page. */
  function update(changes: Record<string, string>) {
    const next = { from, to, source, ...changes }
    setParams(Object.fromEntries(Object.entries(next).filter(([, v]) => v)))
  }
  const setPage = (p: number) => setParams(Object.fromEntries(
    Object.entries({ from, to, source, page: p > 1 ? String(p) : '' }).filter(([, v]) => v)))
  const today = todayInClub()
  const filtered = !!(from || to || source)

  return (
    <>
      <PageHeader title="Посещения" />
      <p className="muted small">
        Посещения отмечаются сканированием QR-пропуска в разделе «Пропуск», проходом через турникет по лицу
        (раздел «Турникеты») или вручную на карточке клиента.
      </p>
      <div className="filters">
        <Field label="С">
          <input type="date" aria-label="С даты" value={from} max={to || undefined} onChange={e => update({ from: e.target.value })} />
        </Field>
        <Field label="По">
          <input type="date" aria-label="По дату" value={to} min={from || undefined} onChange={e => update({ to: e.target.value })} />
        </Field>
        <Field label="Источник">
          <select aria-label="Источник" value={source} onChange={e => update({ source: e.target.value })}>
            <option value="">Все</option>
            {sources.map(s => <option key={s} value={s}>{visitSourceLabel[s]}</option>)}
          </select>
        </Field>
        <Button variant="secondary" onClick={() => update({ from: today, to: today })}>Сегодня</Button>
        {filtered && <Button variant="ghost" onClick={() => setParams({})}>Сбросить</Button>}
      </div>
      <DataState loading={loading} error={error} empty={false} onRetry={reload}>
        {data && (data.items.length === 0
          ? <p className="muted">{filtered ? 'Нет посещений по выбранным условиям.' : 'Посещений пока нет.'}</p>
          : <>
            <table className="table">
              <thead><tr><th>Время</th><th>Клиент</th><th>Источник</th></tr></thead>
              <tbody>
                {data.items.map(v => (
                  <tr key={v.id}>
                    <td>{fmtDateTime(v.visitedAt)}</td>
                    <td><Link to={`/clients/${v.clientId}`}>{v.clientName}</Link></td>
                    <td>{visitSourceLabel[v.source] ?? v.source}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <Pagination page={data.page} totalPages={data.totalPages} totalCount={data.totalCount} onChange={setPage} />
          </>)}
      </DataState>
    </>
  )
}
