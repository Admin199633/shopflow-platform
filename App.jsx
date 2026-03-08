import React, { useState, useEffect } from 'react';

function App() {
  const [health, setHealth] = useState(null);

  useEffect(() => {
    fetch('/api/health')
      .then(r => r.json())
      .then(setHealth)
      .catch(() => setHealth({ status: 'error' }));
  }, []);

  return (
    <div style={{ fontFamily: 'sans-serif', padding: '2rem' }}>
      <h1>ShopFlow 🛒</h1>
      <p>E-Commerce Platform</p>
      <div>
        API Status:{' '}
        <strong>{health ? health.status : 'loading...'}</strong>
      </div>
    </div>
  );
}

export default App;
