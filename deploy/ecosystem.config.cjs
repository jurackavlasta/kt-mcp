// PM2 config on the server: ~/ktmcp/ecosystem.config.cjs (user pocmarana).
// Secrets come from ~/ktmcp/.env (GitHub secret ENV_PRODUCTION), the rest is fixed here.
module.exports = {
  apps: [{
    name: 'KtMcp',
    cwd: '/home/pocmarana/ktmcp',
    script: 'web/dist/index.js',
    node_args: '--env-file=/home/pocmarana/ktmcp/.env',
    watch: false,
    max_memory_restart: '200M',
    env: {
      NODE_ENV: 'production',
      HOST: '127.0.0.1',
      PORT: '8092',
      // Outside web/ so a deployment keeps the OAuth tokens and Claude stays connected
      STATE_DIR: '/home/pocmarana/ktmcp/data',
    },
  }],
};
