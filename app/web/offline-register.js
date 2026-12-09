// Prepare on demand. Service workers require HTTPS or localhost.
globalThis.tripPrepareOffline = async function () {
  if (!navigator.serviceWorker) throw new Error('Offline storage unavailable');
  await navigator.serviceWorker.register(
    new URL('offline-worker.js', document.baseURI),
    { updateViaCache: 'none' },
  );
  await navigator.serviceWorker.ready;
  const controller = await new Promise((resolve) => {
    const check = () => {
      const worker = navigator.serviceWorker.controller;
      if (!worker || !worker.scriptURL.endsWith('/offline-worker.js')) return;
      navigator.serviceWorker.removeEventListener('controllerchange', check);
      resolve(worker);
    };
    navigator.serviceWorker.addEventListener('controllerchange', check);
    check();
  });
  // Ask the controlling worker to verify the cache still contains the bundle.
  await new Promise((resolve, reject) => {
    const channel = new MessageChannel();
    channel.port1.onmessage = ({data}) => {
      channel.port1.close();
      data === true ? resolve() : reject(new Error('Offline bundle incomplete'));
    };
    controller.postMessage('trip-offline-ready', [channel.port2]);
  });
};
