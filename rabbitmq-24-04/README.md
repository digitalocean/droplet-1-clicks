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
# (this wipes users, vhosts, queues, and other app state)
rm -rf /var/lib/rabbitmq/mnesia/*
systemctl start rabbitmq-server
rabbitmqctl await_startup
# Restore the 1-Click admin user after the mnesia wipe (password from first boot)
. /root/.digitalocean_password
echo "${admin_rabbitmq_pass}" | rabbitmqctl add_user admin
rabbitmqctl set_user_tags admin administrator
rabbitmqctl set_permissions -p / admin ".*" ".*" ".*"
# Or set a new password instead:
# NEW_PASS="$(openssl rand -hex 24)"
# echo "${NEW_PASS}" | rabbitmqctl add_user admin
# rabbitmqctl set_user_tags admin administrator
# rabbitmqctl set_permissions -p / admin ".*" ".*" ".*"
# sed -i "s/^admin_rabbitmq_pass=.*/admin_rabbitmq_pass=\"${NEW_PASS}\"/" /root/.digitalocean_password
if rabbitmqctl list_users | awk '{print $1}' | grep -qx guest; then
  rabbitmqctl delete_user guest
fi
```

If the node is part of a cluster, set the **same** new cookie on every node before starting, and follow [RabbitMQ clustering cookie docs](https://www.rabbitmq.com/docs/clustering#erlang-cookie). Clearing `mnesia` on a clustered node requires rejoining the cluster.

After rotation, recreate application users/vhosts/queues as needed (or restore from backup) if you cleared mnesia on a single node that already held data. Management UI login is `admin` with the password in `/root/.digitalocean_password` (`admin_rabbitmq_pass`) after the restore steps above.
