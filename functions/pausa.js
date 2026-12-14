// Ohtli en pausa (14-dic-2026): package.json apunta aquí ("main": "pausa.js") en lugar de index.js,
// así que el despliegue (firebase deploy --only functions --force) borra todas las funciones de
// othli-497404 y sus tareas programadas. Firestore, Storage, Auth y Hosting no se tocan.
//
// Para volver: revertir el commit «Pausa: la app queda sin funciones» (o poner "main": "index.js" en
// package.json) y hacer push a main; el despliegue recrea todas las funciones de index.js.
module.exports = {};
