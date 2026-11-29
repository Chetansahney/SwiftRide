const http = require('http');
const mongoose = require('mongoose');
const app = require('./app');
const { initializeSocket } = require('./socket');
const { env } = require('./config/env');

const server = http.createServer(app);
// Slow-client protection.
server.headersTimeout = 20000;
server.requestTimeout = 60000;
initializeSocket(server);
// Runs due dispatch waves every 2 s (and picks up open requests after a restart).
require('./services/dispatch').startScheduler();
server.listen(env.port, () => console.log(`Server is running on port ${env.port}`));

// Servers with room for the face models (about 510 MB) can load them at
// start-up, so the first face check is quick and memory use stays steady.
// Off by default: a 512 MB server (Render's free plan) can't hold them.
if (process.env.FACE_WARM_ON_START === 'true') require('./services/faceEngine').warm();

process.on('unhandledRejection', (reason) => console.error('[unhandledRejection]', reason));

// Finish in-flight requests before a restart (deploys, server reboots).
function shutdown(signal) {
    console.log(`${signal} received, shutting down`);
    server.close(() => mongoose.connection.close(false).finally(() => process.exit(0)));
    setTimeout(() => process.exit(1), 10000).unref();
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
