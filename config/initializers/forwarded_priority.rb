# Cloudflare and Railway pass the client's address in X-Forwarded-For (and CF-Connecting-IP).
# Neither sets the RFC 7239 Forwarded header, so any value in it came from the client. Rack 3
# reads Forwarded before X-Forwarded-For by default; read only X-Forwarded-For, so request.ip
# and request.remote_ip (Rack::Attack's limits, session records) use the proxies' address.
Rack::Request.forwarded_priority = [:x_forwarded]
