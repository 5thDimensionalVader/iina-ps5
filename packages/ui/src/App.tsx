import { useEffect, useState } from 'react';
import { pluginBridge } from './bridge';
import './ps5.css';

export function App() {
  const [message, setMessage] = useState('Loading…');

  useEffect(() => {
    const unsubscribe = pluginBridge.subscribe('status', ({ message: next }) => setMessage(next));
    pluginBridge.post('requestStatus', undefined);
    return unsubscribe;
  }, []);

  return (
    <main className="ps5-shell">
      <h1>PS5</h1>
      <p>{message}</p>
      <button type="button" onClick={() => pluginBridge.post('closeWindow', undefined)}>
        Close
      </button>
    </main>
  );
}
