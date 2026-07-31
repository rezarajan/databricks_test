worker_processes 1;

events {
  worker_connections 1024;
}

http {
  include       mime.types;
  default_type  application/octet-stream;
  sendfile        on;
  keepalive_timeout  65;

  proxy_request_buffering off;
  client_max_body_size 0;

  # Upstream of `localhost`, not the docker-compose service names ("web",
  # "api") the upstream nginx.conf uses -- Azure Container Apps runs the
  # nginx/web/api/ai containers of this app as sidecars in ONE revision,
  # sharing a single network namespace (like a Kubernetes pod), so they reach
  # each other over 127.0.0.1, never service-name DNS.
  upstream web {
    server 127.0.0.1:${web_port};
  }

  upstream api {
    server 127.0.0.1:${api_port};
  }

  server {
    listen ${listen_port};

    # Socket.IO (collaborative editing presence/comments) -- WebSocket + long-poll.
    location /api/socket.io/ {
      proxy_pass http://api/socket.io/;
      proxy_http_version 1.1;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection "Upgrade";
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;
      proxy_buffering off;
      proxy_cache_bypass $http_upgrade;
      proxy_read_timeout 60s;
      proxy_send_timeout 60s;
    }

    # Yjs CRDT sync (multiplayer notebook/report editing) -- WebSocket + long-poll.
    location /api/v2/yjs/ {
      proxy_pass http://api/v2/yjs/;
      proxy_http_version 1.1;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection "Upgrade";
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;
      proxy_buffering off;
      proxy_cache_bypass $http_upgrade;
      proxy_read_timeout 60s;
      proxy_send_timeout 60s;
    }

    location /api/ {
      proxy_pass http://api/;
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;
    }

    location / {
      proxy_pass http://web/;
      proxy_set_header Host $host;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto $scheme;
    }
  }
}
