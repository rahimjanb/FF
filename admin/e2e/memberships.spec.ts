import { expect, test, type APIRequestContext, type Page } from '@playwright/test'

// Plans, memberships and membership requests against a REAL running backend. Test data is created with unique
// "E2E" names; nothing is deleted. Requires ADMIN_PHONE / ADMIN_PASSWORD (API_URL: API other than :5080).
const adminPhone = process.env.ADMIN_PHONE
const adminPassword = process.env.ADMIN_PASSWORD
const api = process.env.API_URL ?? 'http://localhost:5080'

test.skip(!adminPhone || !adminPassword, 'Set ADMIN_PHONE and ADMIN_PASSWORD')

const stamp = () => Date.now().toString().slice(-7)

async function signIn(page: Page) {
  await page.goto('/login')
  await page.getByLabel('Номер телефона').fill(adminPhone!)
  await page.getByLabel('Пароль').fill(adminPassword!)
  await page.getByRole('button', { name: 'Войти' }).click()
  await expect(page.getByRole('heading', { name: 'Обзор' })).toBeVisible()
}

async function login(request: APIRequestContext, phone: string, password: string) {
  const res = await request.post(`${api}/api/auth/login`, { data: { phone, password } })
  expect(res.ok(), `login ${phone}`).toBeTruthy()
  return (await res.json()).accessToken as string
}

function client(request: APIRequestContext, token: string) {
  const headers = { Authorization: `Bearer ${token}` }
  return {
    post: async (path: string, data: unknown = {}) => {
      const r = await request.post(`${api}${path}`, { data, headers })
      expect(r.ok(), `${path}: ${r.status()}`).toBeTruthy()
      return r.json()
    },
  }
}

const clubToday = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tashkent' }).format(new Date())
const plusDays = (date: string, days: number) => {
  const d = new Date(`${date}T00:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}
const ru = (date: string) => date.split('-').reverse().join('.')

/** A client (own password set) with a one-year membership that started 20 days ago. */
async function clientWithYear(request: APIRequestContext) {
  const s = stamp()
  const admin = client(request, await login(request, adminPhone!, adminPassword!))
  const plan = await admin.post('/api/admin/membership-plans', { name: `E2E Год ${s}`, type: 'Unlimited', durationDays: 365, price: 3600000 })
  const phone = `+99894${s}`
  const created = await admin.post('/api/admin/clients', { phone, password: 'Temp12345', firstName: 'E2E', lastName: `Абонемент ${s}` })
  const membership = await admin.post('/api/admin/memberships', { clientId: created.id, planId: plan.id, startDate: plusDays(clubToday(), -20) })
  const temp = client(request, await login(request, phone, 'Temp12345'))
  const changed = await temp.post('/api/auth/change-password', { currentPassword: 'Temp12345', newPassword: 'MyOwn12345' })
  return { admin, me: client(request, changed.accessToken), plan, membership, id: created.id as string, name: `E2E Абонемент ${s}` }
}

test('plans show the freeze rules and accept a price that is not a multiple of 1000', async ({ page }) => {
  await signIn(page)
  const name = `E2E План ${stamp()}`
  await page.goto('/plans')
  await page.getByRole('button', { name: '+ Новый план' }).click()
  await page.getByLabel('Название').fill(name)
  await page.getByLabel('Срок, дней').fill('365')
  await expect(page.getByText('Заморозка: 3 × до 30 дн.', { exact: false })).toBeVisible()
  await page.getByLabel('Цена, сум').fill('249900')
  await page.getByRole('button', { name: 'Сохранить' }).click()
  const row = page.getByRole('row', { name: new RegExp(name) })
  await expect(row).toContainText('249 900 сум')
  await expect(row).toContainText('3 × до 30 дн.')
})

test('a planned freeze is cancelled, not "unfrozen"; the request queue does not read the end date as the freeze end', async ({ page, request }) => {
  const { admin, me, plan, membership, id, name } = await clientWithYear(request)
  const today = clubToday()
  await admin.post(`/api/admin/memberships/${membership.id}/freeze`, { startDate: plusDays(today, 5), endDate: plusDays(today, 14) })
  await signIn(page)

  await page.goto(`/clients/${id}`)
  const history = page.getByRole('row', { name: new RegExp(plan.name) })
  await expect(history).toContainText(`Запланирована заморозка ${ru(plusDays(today, 5))}`)
  page.once('dialog', d => { expect(d.message()).toContain('Отменить запланированную заморозку'); void d.accept() })
  await history.getByRole('button', { name: 'Отменить заморозку' }).click()
  await expect(history).not.toContainText('Запланирована заморозка')
  await expect(history).toContainText(ru(membership.endDate))

  // Frozen from today: the queue says until when it is frozen and, separately, when it ends.
  const frozen = await admin.post(`/api/admin/memberships/${membership.id}/freeze`, { startDate: today, endDate: plusDays(today, 9) })
  await me.post('/api/me/membership-requests', { planId: plan.id, kind: 'Renew' })
  await page.goto('/requests/memberships')
  const row = page.getByRole('row', { name: new RegExp(name) })
  await expect(row).toContainText(`Заморожен по ${ru(plusDays(today, 9))} · окончание ${ru(frozen.endDate)}`)
})

test('assigning shows the inclusive end date and a start more than a year away is explained in Russian', async ({ page, request }) => {
  const { id, name } = await clientWithYear(request)
  await signIn(page)
  await page.goto(`/clients/${id}`)
  await expect(page.getByRole('heading', { name })).toBeVisible()
  await page.getByRole('button', { name: '+ Назначить' }).click()
  const plan = page.getByLabel('План')
  await plan.selectOption({ index: 1 })
  const days = Number((await plan.locator('option:checked').textContent())!.match(/(\d+) дн\./)![1])
  const start = plusDays(clubToday(), 400)
  await expect(page.getByText(`по ${ru(plusDays(clubToday(), days - 1))} включительно`)).toBeVisible()
  // The date picker limits the range; a typed value beyond it still gets a clear answer from the API.
  const input = page.getByLabel('Дата начала')
  await expect(input).toHaveAttribute('max', plusDays(clubToday(), 366))
  await input.evaluate(el => el.removeAttribute('max'))
  await input.fill(start)
  await page.getByRole('button', { name: 'Назначить', exact: true }).click()
  await expect(page.getByText('Дата начала должна быть в пределах года от сегодняшнего дня.')).toBeVisible()
})
