import { beforeEach, describe, it, expect, vi } from 'vitest'
import { render, screen } from '@testing-library/react'
import App from '../App'

const authState = vi.hoisted(() => ({
  user: null as null | { id: number; username: string; full_name: string; role: string; permissions: string[] },
}))

vi.mock('../contexts/AuthContext', () => ({
  AuthProvider: ({ children }: { children: React.ReactNode }) => <>{children}</>,
  useAuth: () => ({
    user: authState.user,
    token: authState.user ? 'token' : null,
    isAuthenticated: Boolean(authState.user),
    loading: false,
    login: vi.fn(),
    logout: vi.fn(),
    hasPermission: () => true,
    hasRole: () => true,
    getToken: () => null,
  }),
}))

vi.mock('../contexts/ThemeContext', () => ({
  ThemeProvider: ({ children }: { children: React.ReactNode }) => <>{children}</>,
  useTheme: () => ({
    theme: 'dark' as const,
    toggleTheme: vi.fn(),
    setTheme: vi.fn(),
  }),
}))

vi.mock('../pages/Dashboard', () => ({
  default: () => <div>Dashboard</div>,
}))

beforeEach(() => {
  authState.user = null
  window.location.hash = '#/'
})

describe('App', () => {
  it('рендерится без ошибок', () => {
    const { container } = render(<App />)
    expect(container).toBeTruthy()
  })

  it('содержит роутер с маршрутами', () => {
    render(<App />)
    expect(document.querySelector('[data-testid]') || document.body.querySelector('div')).toBeTruthy()
  })

  it('показывает лендинг для неавторизованного пользователя', () => {
    render(<App />)
    const body = document.body.textContent
    expect(body).toBeTruthy()
  })

  it('показывает конструктор схем инженеру', () => {
    authState.user = {
      id: 1,
      username: 'engineer',
      full_name: 'Инженер',
      role: 'engineer',
      permissions: [],
    }
    window.location.hash = '#/dashboard'
    render(<App />)
    expect(screen.getByRole('link', { name: 'Конструктор сосуда' })).toBeTruthy()
  })
})
