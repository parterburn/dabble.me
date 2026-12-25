# Be sure to restart your server when you modify this file.

# Add new mime types for use in respond_to blocks:
# Mime::Type.register "text/richtext", :rtf

Mime::Type.register 'text/txt', :txt

# public/site.webmanifest, which names the Home Screen app. By the HTML standard browsers pass over
# one that isn't sent as JSON, and files with an ending Rack doesn't know go out as plain text.
Rack::Mime::MIME_TYPES['.webmanifest'] ||= 'application/manifest+json'
