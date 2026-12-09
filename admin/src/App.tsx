import { useEffect, useState } from 'react'
import { BrowserRouter, Navigate, NavLink, Outlet, Route, Routes, useLocation } from 'react-router'
import { api, qs } from './api/client'
import type { AdminDashboard, Paged } from './api/types'
import { AuthProvider, useAuth } from './auth/AuthContext'
import { Icon, type IconName } from './components/icons'
import { Spinner } from './components/ui'
import { ChangePasswordPage } from './pages/ChangePasswordPage'
import { CheckInPage } from './pages/CheckInPage'
import { ClientDetailPage } from './pages/ClientDetailPage'
import { ClientsPage } from './pages/ClientsPage'
import { AccessPage } from './pages/AccessPage'
import { BannersPage } from './pages/BannersPage'
import { DashboardPage } from './pages/DashboardPage'
import { LoginPage } from './pages/LoginPage'
import { MembershipRequestsPage } from './pages/MembershipRequestsPage'
import { MembershipsPage } from './pages/MembershipsPage'
import { PlansPage } from './pages/PlansPage'
import { ReportsPage } from './pages/ReportsPage'
import { IntegrationsPage } from './pages/IntegrationsPage'
import { SmsSettingsPage } from './pages/SmsSettingsPage'
import { GeneralSettings, SettingsPage } from './pages/SettingsPage'
import { RequestsPage } from './pages/RequestsPage'
import { TrainersPage } from './pages/TrainersPage'
import { VisitsPage } from './pages/VisitsPage'
import { fullName } from './lib/format'

type NavItem = { to: string; label: string; icon: IconName; end?: boolean; count?: 'requests' }

/** Sections of the menu; the first one has no title (daily work at the desk). */
const navGroups: { title?: string; items: NavItem[] }[] = [
  {
    items: [
      { to: '/', label: 'Обзор', icon: 'dashboard', end: true },
      { to: '/check-in', label: 'Пропуск', icon: 'scan' },
    ],
  },
  {
    title: 'Клиенты',
    items: [
      { to: '/clients', label: 'Клиенты', icon: 'users' },
      { to: '/memberships', label: 'Абонементы', icon: 'card' },
      { to: '/requests', label: 'Заявки', icon: 'inbox', count: 'requests' },
      { to: '/visits', label: 'Посещения', icon: 'door' },
    ],
  },
  {
    title: 'Клуб',
    items: [
      { to: '/trainers', label: 'Тренеры', icon: 'dumbbell' },
      { to: '/plans', label: 'Планы', icon: 'list' },
      { to: '/banners', label: 'Баннеры', icon: 'image' },
      { to: '/access', label: 'Турникеты', icon: 'face' },
    ],
  },
  {
    title: 'Управление',
    items: [
      { to: '/reports', label: 'Отчёты', icon: 'chart' },
      { to: '/settings', label: 'Настройки', icon: 'settings' },
    ],
  },
]

/** Requests waiting for an answer (trainer requests and membership requests), shown next to «Заявки». */
function usePendingRequests(path: string): number {
  const [count, setCount] = useState(0)
  useEffect(() => {
    let alive = true
    Promise.all([
      api<AdminDashboard>('/api/admin/dashboard').then(d => d.pendingTrainerRequests),
      api<Paged<unknown>>(`/api/admin/membership-requests${qs({ status: 'Pending', page: 1, pageSize: 1 })}`).then(p => p.totalCount),
    ]).then(([a, b]) => { if (alive) setCount(a + b) }).catch(() => {})
    return () => { alive = false }
  }, [path])
  return count
}

function Layout() {
  const { user, loading, logout } = useAuth()
  const location = useLocation()
  const [menuOpen, setMenuOpen] = useState(false)
  const pending = usePendingRequests(location.pathname)
  // The phone menu closes when a page opens from it.
  const closeMenu = () => setMenuOpen(false)
  if (loading) return <div className="center"><Spinner /></div>
  // Remember the page (a deep link or where the session ended) to return to it after signing in.
  if (!user) return <Navigate to="/login" replace state={{ from: location.pathname + location.search + location.hash }} />
  if (user.mustChangePassword) return <ChangePasswordPage forced />
  return (
    <div className={`shell${menuOpen ? ' menu-open' : ''}`}>
      <header className="topbar">
        <img src="/ff-logo-white.png" alt="Fitness Formula" className="topbar-logo" />
        <button className="topbar-menu" aria-label={menuOpen ? 'Закрыть меню' : 'Открыть меню'} aria-expanded={menuOpen}
          onClick={() => setMenuOpen(o => !o)}>
          <Icon name={menuOpen ? 'close' : 'menu'} size={22} />
        </button>
      </header>
      <aside className="sidebar">
        <div className="brand"><img src="/ff-logo-white.png" alt="Fitness Formula" /><span>Администратор</span></div>
        <nav>
          {navGroups.map((g, i) => (
            <div className="nav-group" key={g.title ?? i}>
              {g.title && <div className="nav-title">{g.title}</div>}
              {g.items.map(n => (
                <NavLink key={n.to} to={n.to} end={n.end} onClick={closeMenu}>
                  <Icon name={n.icon} />
                  <span>{n.label}</span>
                  {n.count === 'requests' && pending > 0 && <b className="nav-count" aria-hidden title={`Ждут ответа: ${pending}`}>{pending}</b>}
                </NavLink>
              ))}
            </div>
          ))}
        </nav>
        <div className="sidebar-footer">
          <div className="sidebar-user">
            <span className="sidebar-avatar" aria-hidden>{initials(user)}</span>
            <span className="sidebar-name">{fullName(user)}</span>
          </div>
          <NavLink to="/password" className="sidebar-link" onClick={closeMenu}><Icon name="key" size={16} />Сменить пароль</NavLink>
          <button className="sidebar-link" onClick={logout}><Icon name="logout" size={16} />Выйти</button>
        </div>
      </aside>
      <div className="menu-scrim" onClick={closeMenu} aria-hidden />
      <main className="content"><Outlet /></main>
    </div>
  )
}

function initials(p: { firstName: string; lastName: string }): string {
  return ((p.firstName?.[0] ?? '') + (p.lastName?.[0] ?? '')).toUpperCase() || '·'
}

export default function App() {
  return (
    <AuthProvider>
      <BrowserRouter>
        <Routes>
          <Route path="/login" element={<LoginPage />} />
          <Route element={<Layout />}>
            <Route index element={<DashboardPage />} />
            <Route path="check-in" element={<CheckInPage />} />
            <Route path="clients" element={<ClientsPage />} />
            <Route path="clients/:id" element={<ClientDetailPage />} />
            <Route path="memberships" element={<MembershipsPage />} />
            <Route path="plans" element={<PlansPage />} />
            <Route path="trainers" element={<TrainersPage />} />
            <Route path="requests" element={<RequestsPage />} />
            <Route path="requests/memberships" element={<MembershipRequestsPage />} />
            <Route path="visits" element={<VisitsPage />} />
            <Route path="access" element={<AccessPage />} />
            <Route path="banners" element={<BannersPage />} />
            <Route path="reports" element={<ReportsPage />} />
            <Route path="settings" element={<SettingsPage />}>
              <Route index element={<Navigate to="general" replace />} />
              <Route path="general" element={<GeneralSettings />} />
              <Route path="integrations" element={<IntegrationsPage />} />
              <Route path="sms" element={<SmsSettingsPage />} />
            </Route>
            <Route path="password" element={<ChangePasswordPage />} />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Route>
        </Routes>
      </BrowserRouter>
    </AuthProvider>
  )
}
