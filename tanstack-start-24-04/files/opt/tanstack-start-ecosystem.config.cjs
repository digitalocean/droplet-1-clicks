module.exports = {
  apps: [
    {
      name: 'tanstack-start',
      cwd: '/var/www/app',
      script: '.output/server/index.mjs',
      interpreter: 'node',
      env: {
        NODE_ENV: 'production',
        HOST: '127.0.0.1',
        PORT: '3000',
        NITRO_HOST: '127.0.0.1',
        NITRO_PORT: '3000',
      },
    },
  ],
};
