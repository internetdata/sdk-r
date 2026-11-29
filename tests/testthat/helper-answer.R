# The eight flags the API serves on a paid plan and a free key's full answers, and not to a keyless
# caller.
paid_flags <- c("is_bot", "is_carrier", "is_satellite", "is_ssh", "is_smtp", "is_web",
    "is_dns_resolver", "is_bittorrent")

# What a full answer carries and the basics leave out: the address's company and its abuse contact.
paid_objects <- list(
    company = list(name = "Google LLC", domain = "google.com"),
    abuse = list(email = "network-abuse@google.com"))

# The smallest answer the pinned spec accepts for an address: every required member, nothing else.
# That is a keyless answer's shape, with none of the paid flags, no `asn$type`, no `company` and no
# `abuse`.
answer_body <- function(ip, ...) {
    empty <- structure(list(), names = character(0))
    utils::modifyList(list(ip = ip, is_bogon = FALSE, is_tor = FALSE, is_relay = FALSE,
        is_anycast = FALSE, tor = empty, relay = empty,
        location = as.list(stats::setNames(rep("", 10), c("continent", "continent_name", "country",
            "country_name", "timezone", "currency_code", "currency_name", "currency_symbol", "flag_emoji",
            "flag_unicode"))),
        asn = list(asn = 15169L, name = "Google LLC", domain = "google.com",
            prefix = "8.8.8.0/24", country = "US", rpki_status = "valid"),
        hostname = ""), list(...))
}
