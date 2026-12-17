import React from 'react';
import ReactDOM from 'react-dom/client';
import App from './App';
import { ReleaseProvider } from './contexts/ReleaseContext';
import './index.css';
import './styles/workspace-ui.css';
import './styles/ui-accessibility.css';
import { ThemeProvider } from './contexts/ThemeContext';
import { ToastProvider } from './contexts/ToastContext';
import { initSentry } from './lib/sentry';

initSentry();

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error("Could not find root element to mount to");
}

const root = ReactDOM.createRoot(rootElement);
root.render(
  <React.StrictMode>
    <ThemeProvider>
      <ToastProvider>
        <ReleaseProvider><App /></ReleaseProvider>
      </ToastProvider>
    </ThemeProvider>
  </React.StrictMode>
);
