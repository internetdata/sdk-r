# [<img src="https://s3.internetdata.io/internetdata-public/brand/mark.svg" alt="InternetData" height="28"/>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r) InternetData R Client Library

[![CRAN](https://www.r-pkg.org/badges/version/internetdata)](https://cran.r-project.org/package=internetdata)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/internetdata/sdk-r/blob/main/LICENSE.md)

The official R client library for the [InternetData](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r) API.

It tells you what the API says about an IP address, an AS or a domain: where it is, who runs it, whether it is a VPN, proxy, Tor node or hosting server, and what it serves.

## Getting Started

```r
install.packages("internetdata")
```

Requires R 4.1 or newer. [curl](https://cran.r-project.org/package=curl) and [jsonlite](https://cran.r-project.org/package=jsonlite) are its only dependencies.

## Usage

**Start with a free API key**, no card needed: create one in the [console](https://app.internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r) and pass it in. A free key answers the basics on its organization's quota: the Tor, relay and anycast flags, the hostname, `location` to the country and `asn` without its `type`, an AS's registry row, and a domain's registration and record-type flags. Past the quota, each lookup fails with `quota_exceeded` until the quota resets. A paid plan answers more, the company and its abuse contact, the VPN and proxy flags, the city, WHOIS, the services and a domain's records among them, at the volume you need ([pricing](https://internetdata.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r)).

```r
library(internetdata)

client <- internetdata_client(api_key = Sys.getenv("INTERNETDATA_API_KEY"))

answer <- client$lookup("146.70.116.130")
answer$location$country  # "AT"
answer$asn$name          # "M247 Europe SRL"
```

The answer is the API's JSON as a list, and a member the API adds later appears in it.

### A paid plan's fields

A paid plan answers more: the VPN, proxy, hosting and CDN flags, the detail behind each flag (`bot` names whose bot uses the address), the city, the company and its abuse contact, the Whois records and more, each on a plan that includes it.

```r
answer <- client$lookup("146.70.116.130")
answer$is_vpn         # TRUE, on a paid plan
answer$vpn$provider   # "mullvad", on a paid plan
answer$location$city  # "Vienna", on a paid plan
answer$company$name   # who uses the address, on a paid plan that includes it
```

A member your plan does not include is absent from the answer, the company among them, so check before reading into one.

### AS numbers and domains

```r
client$lookup_asn(9009)$name                 # "M247 Europe SRL"
client$lookup_domain("example.com")$has_mx   # TRUE
```

The basics answer an AS's registration, and whether a domain is registered and which record types it has. A paid plan adds more, each on a plan that includes it: the AS's Whois record, prefixes, rank, Tier 1 flag, upstreams, peers, downstreams and hosted domains, and the domain's records, the network announcing each of its addresses, the other domains on its first IPv4 address, IP ranges, whether it is disposable, what its home page says and links to, and the domains whose home page redirects or links to it. Neither is cached or batched.

### Your own address

```r
client$my_ip()$ip  # the address we saw this call come from
```

Same answer `lookup` would give for that address, and the same cost against your organization's quota. It is not cached, since a machine that moves between networks would otherwise be told where it used to be.

### Your plan and usage

```r
account <- client$my_entitlement()
account$plan$key         # the plan's key, never renamed
account$plan$name        # the name to show
account$usage$requests   # 580
account$usage$window_end # when the quota resets
```

Show `name` and compare against `key`: a plan's name can change, and its key never does. Usage counts against your organization's quota, from `window_start` to `window_end`: the same number a lookup is gated on. `hard_limit` is where answers stop (on the free plan, the quota); `NULL` means never, the normal state of a paid plan with no overage cap, which is not the same as zero.

### Batch lookup

```r
answers <- client$lookup_batch(c("1.1.1.1", "8.8.8.8", "10.0.0.1"))
answers[["8.8.8.8"]]$asn$name
```

The result is a named list with one entry per distinct address. An address that failed holds its error rather than failing the batch, a `quota_exceeded` one if the API refused it for a spent quota. The batch endpoint needs a paid plan, and any number of addresses is sent in chunks of up to 1000 addresses and 512 KB, up to `concurrency` (8) at once, so a very long line never fails the others.

### Caching

Each client keeps up to 10,000 answers for an hour, so asking about an address again costs nothing. `internetdata_client(cache_size = 0)` turns it off, `cache_ttl` sets the hour in seconds, and `client$clear_cache()` empties it.

### Private and reserved addresses

A private, loopback, link-local, documentation or otherwise reserved address is answered locally, never sent, with `is_bogon` set to `TRUE`, every flag `FALSE` and every detail empty. `is_bogon()` is the same check without a client:

```r
is_bogon("10.0.0.1")  # TRUE
is_bogon("8.8.8.8")   # FALSE
```

An IPv4-mapped IPv6 address is read as the IPv4 address it carries, and an IPv6 address with a zone (`fe80::1%eth0`) is judged without it. Every spelling of an IPv6 address is one address: one request and one cache entry, while a batch keys each answer by the address as you passed it.

### Errors

Every failure is a condition of class `internetdata_error`, carrying `kind`, `status`, `retryable` and `retry_after`:

```r
tryCatch(client$lookup("146.70.116.130"), internetdata_error = function(e) {
    message(e$kind, ": ", conditionMessage(e))
})
```

`kind` is one of `bad_request`, `unauthorized`, `forbidden`, `rate_limited`, `quota_exceeded`, `server_error` or `network`, and each is also a class of its own (`internetdata_rate_limited`).

`rate_limited` and `quota_exceeded` both arrive as HTTP 429 and are not the same thing: a rate limit passes if you wait, while `quota_exceeded` is a `429` without `Retry-After`: a spent quota, the organization's (or a paid key's overage cap), or with no key the address's own. It lasts until the quota resets. The library retries rate limits for you, and server and network failures, but never a spent quota or anything else you sent. It waits the `Retry-After` the API sent, or its own backoff from 250 ms when that is past about 24.8 days.

### Timeouts and retries

Each attempt gives up after 30 seconds, and a transient failure is retried twice. Both can be changed for the client, and for a single call:

```r
client <- internetdata_client(timeout = 10, retries = 4)
```

The timeout is in seconds and applies to each attempt, body included, so a retried call can take longer in total, and 0 means no bound. An attempt that runs out of time fails as a retryable `network` error. A timeout or retry count no call can use is refused where you pass it, before any request.

### Absent is not false

The basics leave out `is_vpn`, the five proxy flags, `is_hosting`, `is_cdn`, `is_bot`, `is_carrier`, `is_satellite`, the five service flags (`is_ssh`, `is_smtp`, `is_web`, `is_dns_resolver` and `is_bittorrent`) and `is_place`, the detail behind every flag but Tor's and relay's, the Whois records, `reverse_ip` (and `hosted_domains`, its deprecated name), `company`, `abuse` and `asn$type`, and inside `location` the city, region and coordinates. `cap_reached` is `FALSE` on every answer: a key past its organization's quota, or a paid key's overage cap, is refused with a `429` rather than answered, and the member stays for the clients that read it. A member the answer leaves out is absent from the list, never `FALSE`:

```r
isTRUE(answer$is_vpn)  # when you only want the flag
is.null(answer$is_vpn) # in the basics: not in this answer
```

## Documentation

The API reference is at [docs.internetdata.io](https://docs.internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r), and `?internetdata_client` documents every option.

## Other Libraries

There are official InternetData client libraries available for many languages including PHP, Python, Go, Java, and Ruby. See our GitHub at https://github.com/internetdata for more.

## About InternetData

Geolocation, anonymity, ownership, network, service and domain data for any IP address, AS or domain, by API or as databases you download.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.internetdata.io/internetdata-public/brand/logo-dark.svg"><img src="https://s3.internetdata.io/internetdata-public/brand/logo.svg" alt="InternetData" height="40"/></picture>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-r)

## License

This project is licensed under the [MIT License](https://github.com/internetdata/sdk-r/blob/main/LICENSE.md).
