# RabbitMQ 1-Click (Ubuntu 24.04)

## Existing droplet remediation (MP-9242)

Images built before this fix share one Erlang distribution cookie across droplets.
On any already-deployed RabbitMQ 1-Click droplet, rotate the cookie and remove `guest`:

```bash
systemctl stop rabbitmq-server
COOKIE="$(openssl rand -hex 32)"
printf '%s' "${COOKIE}" > /var/lib/rabbitmq/.erlang.cookie
chown rabbitmq:rabbitmq /var/lib/rabbitmq/.erlang.cookie
chmod 400 /var/lib/rabbitmq/.erlang.cookie
# Keep root's copy in sync if present (rabbitmqctl as root)
printf '%s' "${COOKIE}" > /root/.erlang.cookie
chmod 400 /root/.erlang.cookie
# Single-node: clear node database so it restarts cleanly with the new cookie
rm -rf /var/lib/rabbitmq/mnesia/*
systemctl start rabbitmq-server
rabbitmqctl await_startup
if rabbitmqctl list_users | awk '{print $1}' | grep -qx guest; then
  rabbitmqctl delete_user guest
fi
```

If the node is part of a cluster, set the **same** new cookie on every node before starting, and follow [RabbitMQ clustering cookie docs](https://www.rabbitmq.com/docs/clustering#erlang-cookie). Clearing `mnesia` on a clustered node requires rejoining the cluster.

After rotation, recreate application users/vhosts/queues as needed (or restore from backup) if you cleared mnesia on a single node that already held data.
