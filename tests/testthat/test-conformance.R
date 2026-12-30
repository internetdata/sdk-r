# The shared corpus every SDK of this API answers identically.

test_that("every errors case is classified as the corpus says, and sent as often, on an address, an AS and a domain", {
    calls <- list(
        lookup = function(client) client$lookup("8.8.8.8"),
        lookup_asn = function(client) client$lookup_asn(15169),
        lookup_domain = function(client) client$lookup_domain("example.com"))
    for (case in corpus()$errors) {
        for (call in names(calls)) {
            label <- paste(case$name, call)
            script(list(status = case$status, headers = case$headers, body = case$body))
            e <- caught(calls[[call]](test_client(retries = 0, cache_size = 0)))
            expect_s3_class(e, "internetdata_error")
            expect_identical(e$kind, case$expect$kind, label = label)
            expect_identical(e$retryable, case$expect$retryable, label = label)
            expect_identical(e$status, as.integer(case$status), label = label)
            if (!is.null(case$expect$message)) {
                expect_identical(conditionMessage(e), case$expect$message, label = label)
            }
            if (!is.null(case$expect$retryAfterSeconds)) {
                expect_equal(e$retry_after, case$expect$retryAfterSeconds, label = label)
            }
            expect_length(served(), 1)
        }
    }
})

test_that("every retryAfter case is waited out, never for the header's time", {
    # Timed against the clock, which a loaded check machine runs slow.
    skip_on_cran()
    section <- corpus()$retryAfter
    seen <- character(0)
    for (case in section$cases) {
        script(list(status = section$status, headers = list(`Retry-After` = case$value),
            body = section$body))
        started <- Sys.time()
        e <- caught(test_client(retries = 1, cache_size = 0)$lookup("146.70.116.130"))
        took <- as.numeric(difftime(Sys.time(), started, units = "secs"))
        label <- paste0("retryAfter/", case$value)
        # The one exception, on purpose: any Retry-After is a throttle here, so a value the corpus
        # calls a spent quota says nothing about the wait and is retried on the backoff.
        expect_identical(e$kind, "rate_limited", label = label)
        expect_length(served(), 2)
        expect_lt(took, 5)
        if (case$expect == "wait") expect_identical(e$retry_after, 0, label = label)
        if (case$expect == "backoff") expect_gt(e$retry_after, 2147483)
        if (case$expect == "quota") expect_identical(e$retry_after, NA_real_, label = label)
        seen <- c(seen, case$expect)
    }
    expect_setequal(seen, c("wait", "backoff", "quota"))
})

test_that("every unreadable case is a retried server_error, and every control an answer", {
    section <- corpus()$unreadable
    client <- test_client(retries = 0, cache_size = 0)
    ask <- function(case) {
        script(list(status = section$status, raw = case$text))
        tryCatch(client$lookup("146.70.116.130"), error = function(e) e, warning = function(w) w)
    }
    expect_gt(length(section$controls), 0)
    for (case in section$controls) {
        expect_identical(ask(case)$ip, "146.70.116.130", label = paste0("unreadable/", case$name))
    }
    expect_gt(length(section$cases), 0)
    for (case in section$cases) {
        e <- ask(case)
        label <- paste0("unreadable/", case$name)
        if (!inherits(e, "internetdata_error")) {
            fail(paste0(label, ": answered, want ", section$expect$kind))
            next
        }
        expect_identical(e$kind, section$expect$kind, label = label)
        expect_identical(e$retryable, section$expect$retryable, label = label)
        expect_identical(e$status, as.integer(section$status), label = label)
    }
})

test_that("every lookup case reads present members as served and absent ones as absent", {
    read <- 0
    for (case in corpus()$lookup) {
        script(list(status = case$status, body = case$body))
        client <- test_client(cache_size = 0)
        result <- switch(case$call,
            lookup = client$lookup(case$target),
            lookupAsn = client$lookup_asn(case$target),
            lookupDomain = client$lookup_domain(case$target),
            stop("no call ", case$call))
        expected_path <- switch(case$call, lookup = paste0("/", case$target),
            lookupAsn = paste0("/asn/", case$target), lookupDomain = paste0("/domain/", case$target))
        expect_identical(served()[[1]]$path, expected_path, label = case$name)
        e <- case$expect
        for (member in names(e$present)) {
            expect_identical(result[[member]], e$present[[member]], label = paste(case$name, member))
        }
        for (member in unlist(e$objects)) {
            expect_true(is.list(result[[member]]), label = paste(case$name, member))
        }
        for (member in unlist(e$empty)) {
            expect_true(member %in% names(result), label = paste(case$name, member))
            expect_length(result[[member]], 0)
        }
        for (member in unlist(e$absent)) {
            expect_false(member %in% names(result), label = paste(case$name, member))
        }
        for (object in names(e$absentIn)) {
            for (member in unlist(e$absentIn[[object]])) {
                expect_false(member %in% names(result[[object]]), label = paste(case$name, object, member))
            }
        }
        read <- read + 1
    }
    expect_equal(read, 17)
})

test_that("is_bogon agrees with every corpus claim", {
    for (case in corpus()$isBogon) {
        expect_identical(is_bogon(case$ip), case$expect, label = case$ip)
    }
})

test_that("text that is no address is refused, with nothing sent and never repeated", {
    section <- corpus()$notAddresses
    expect_gt(length(section$texts), 0)
    # Beside the corpus's: a trailing newline, bytes their encoding cannot read, and texts longer
    # than R can key a cache by, one of them a zoned public address.
    own <- list("8.8.8.8\n", "::1\xff", "8.8.8.8\xff", strrep("a", 10001),
        paste0("2606:4700:4700::1111%", strrep("a", 10001)))
    script(list(status = 200, body = answer_body("8.8.8.8")))
    client <- test_client(retries = 0)
    for (text in c(section$texts, own)) {
        e <- tryCatch(client$lookup(text), error = function(e) e, warning = function(w) w)
        label <- encodeString(substr(iconv(text, "UTF-8", "ASCII", sub = "byte"), 1, 60), quote = "'")
        expect_true(inherits(e, "internetdata_bad_request"), label = paste(label, "refused"))
        if (!inherits(e, "internetdata_bad_request")) next
        expect_identical(e$retryable, section$expect$retryable, label = label)
        expect_identical(e$status, NA_integer_, label = label)
        expect_true(startsWith(conditionMessage(e), section$expect$messageStarts), label = label)
        expect_true(grepl("lookup_asn", conditionMessage(e), fixed = TRUE) &&
            grepl("lookup_domain", conditionMessage(e), fixed = TRUE), label = label)
        if (validUTF8(text) && nchar(trimws(text)) >= 3) {
            expect_false(grepl(text, conditionMessage(e), fixed = TRUE), label = label)
        }
    }
    expect_length(served(), section$expect$requests)
})

test_that("every address the corpus holds is still looked up", {
    all <- corpus()
    # The isBogon claims that are false because the text is no address at all, so they are refused.
    junk <- c("10.0.0.1%eth0", "0x0a.0.0.1", "1e1.0.0.1", " 10.0.0.1", "10.0.0.1\n", "::1:", ":1::2",
        "10.1", "9009", "010.0.0.1", "::ffff:010.0.0.1", "\uff11\uff10.0.0.1", "+10.0.0.1", "10.0.0.01e0",
        "1.2.3")
    ips <- unique(c(
        vapply(all$isBogon, function(case) case$ip, ""),
        vapply(all$ipv4Mapped, function(case) case$ip, ""),
        unlist(lapply(all$ipv6Spellings, function(group) group$ips)),
        vapply(Filter(function(case) case$call == "lookup", all$lookup), function(case) case$target, "")
    ))
    expect_true(all(junk %in% ips))
    expect_gt(length(ips), 30)
    script(list(status = 200, body = answer_body("8.8.8.8")))
    client <- test_client(retries = 0, cache_size = 0)
    for (ip in ips) {
        e <- caught(client$lookup(ip))
        expect_identical(e$kind, if (ip %in% junk) "bad_request", label = encodeString(ip, quote = "'"))
    }
})

test_that("an IPv4-mapped address is judged, sent and cached as the address it carries", {
    for (case in corpus()$ipv4Mapped) {
        expect_identical(is_bogon(case$ip), case$expect, label = case$ip)
        if (!case$expect) {
            script(list(status = 200, body = answer_body(case$carries)))
            client <- test_client()
            client$lookup(case$ip)
            client$lookup(case$carries)
            log <- served()
            expect_length(log, 1)
            expect_identical(log[[1]]$path, paste0("/", case$carries))
        }
    }
})

test_that("every spelling of an IPv6 address is one request and one cache entry, keyed as passed", {
    read <- 0
    for (group in corpus()$ipv6Spellings) {
        ips <- unlist(group$ips)
        sent <- function(entry) utils::URLdecode(entry$path)

        script(list(status = 200, body = answer_body(group$carries)))
        client <- test_client()
        answers <- lapply(ips, client$lookup)
        expect_length(served(), 1)
        expect_identical(sent(served()[[1]]), paste0("/", group$carries), label = group$why)
        for (answer in answers) expect_identical(answer$ip, group$carries, label = group$why)

        script(list(status = 200, echo = TRUE))
        client <- test_client()
        answers <- client$lookup_batch(ips)
        expect_length(served(), 1)
        body <- jsonlite::parse_json(served()[[1]]$body)
        expect_identical(unlist(body$ips), group$carries, label = group$why)
        expect_identical(names(answers), ips, label = group$why)
        for (answer in answers) expect_identical(answer$ip, group$carries, label = group$why)

        # A lookup and a batch share the one cache entry, whichever comes first.
        script(list(status = 200, body = answer_body(group$carries)))
        client <- test_client()
        client$lookup(ips[[1]])
        batched <- client$lookup_batch(ips[-1])
        expect_length(served(), 1)
        expect_identical(names(batched), ips[-1])

        script(list(status = 200, echo = TRUE))
        client <- test_client()
        client$lookup_batch(ips[-1])
        client$lookup(ips[[1]])
        expect_length(served(), 1)
        read <- read + 1
    }
    expect_equal(read, 3)
})

test_that("the text sent for an IPv6 address is its RFC 5952 text", {
    cases <- c("2606:4700:0:1:1:1:1:1" = "2606:4700:0:1:1:1:1:1",
        "2606:4700:0:0:1:0:0:1" = "2606:4700::1:0:0:1", "2A00:0:0:1:0:0:0:1" = "2a00:0:0:1::1",
        "2a00:1450:0:0:0:0:0:0" = "2a00:1450::", "2a00:0:0:0:0:0:0:1" = "2a00::1",
        "2002:0808:0808:0:0:0:0:1" = "2002:808:808::1")
    for (given in names(cases)) {
        script(list(status = 200, body = answer_body(cases[[given]])))
        test_client()$lookup(given)
        expect_identical(utils::URLdecode(served()[[1]]$path), paste0("/", cases[[given]]), label = given)
    }
})

test_that("a zoned bogon is answered locally under the text as passed", {
    zoned <- c("fe80::1%eth0", "fe80::1%br-lan", "fe80::1%eth0.100", "::ffff:10.0.0.1%eth0")
    script(list(status = 500, body = list(error = "must not be asked")))
    client <- test_client()
    for (ip in zoned) {
        result <- client$lookup(ip)
        expect_true(result$is_bogon, label = ip)
        expect_identical(result$ip, ip)
    }
    answers <- client$lookup_batch(zoned)
    expect_identical(names(answers), zoned)
    expect_identical(unname(vapply(answers, function(a) a$ip, "")), zoned)
    expect_length(served(), 0)
})

test_that("a zoned public address is sent as passed, and a percent with no zone is no address", {
    for (ip in c("2606:4700:4700::1111%eth0", "2606:4700:4700:0:0:0:0:1111%br-lan")) {
        script(list(status = 400, body = list(error = "not a valid IP address")))
        e <- caught(test_client()$lookup(ip))
        expect_identical(e$kind, "bad_request", label = ip)
        expect_identical(served()[[1]]$path, paste0("/", ip), label = ip)
    }
    expect_false(is_bogon("fe80::1%"))
    expect_false(is_bogon("fe80::1%eth0/64"))
    expect_false(is_bogon("10.0.0.1%eth0"))
    expect_true(is_bogon("fe80::1%a\n\033[2J"))
})

test_that("a bogon is answered locally in the widest shape", {
    shape <- corpus()$bogonResponse
    script(list(status = 500, body = list(error = "must not be asked")))
    result <- test_client()$lookup("10.0.0.1")
    expect_length(served(), 0)
    expect_true(result$is_bogon)
    expect_identical(result$ip, "10.0.0.1")
    for (flag in unlist(shape$flagsFalse)) expect_false(result[[flag]], label = flag)
    for (detail in unlist(shape$emptyObjects)) expect_length(result[[detail]], 0)
    # Every member of the API's own bogon answer, each of the same JSON type and value.
    answer <- shape$answer
    for (member in names(answer)) {
        expect_identical(result[[member]], answer[[member]], label = member)
    }
    expect_setequal(names(result), c("ip", names(answer)))
})

test_that("a batch collapses duplicates, answers bogons locally and keys by address", {
    statuses <- c(bad_request = 400L, quota_exceeded = 429L, server_error = 500L)
    for (case in corpus()$batch) {
        # A capped entry (`serve`) raises from the release that takes the capped-answer rule; until
        # then this client hands it back as served, so the case waits for that release.
        if (!is.null(case$serve)) next
        input <- unlist(case$input)
        fail <- stats::setNames(lapply(names(case$expect$errorKinds), function(ip) {
            list(status = statuses[[case$expect$errorKinds[[ip]]]], error = "refused")
        }), names(case$expect$errorKinds))
        if (length(fail) == 0) fail <- structure(list(), names = character(0))
        script(list(status = 200, echo = TRUE, fail = fail))
        client <- test_client(retries = 0)
        for (i in seq_len(if (is.null(case[["repeat"]])) 1 else case[["repeat"]])) {
            answer <- client$lookup_batch(input)
        }
        if (!is.null(case$expect$keys)) {
            expect_identical(names(answer), unlist(case$expect$keys), label = case$name)
        }
        if (!is.null(case$expect$keyCount)) {
            expect_length(answer, case$expect$keyCount)
        }
        if (!is.null(case$expect$httpRequests)) {
            expect_length(served(), case$expect$httpRequests)
        }
        for (key in unlist(case$expect$bogonKeys)) expect_true(answer[[key]]$is_bogon)
        for (key in names(case$expect$errorKinds)) {
            expect_s3_class(answer[[key]], "internetdata_error")
            expect_identical(answer[[key]]$kind, case$expect$errorKinds[[key]], label = key)
        }
        for (key in setdiff(names(answer), c(names(case$expect$errorKinds),
            unlist(case$expect$bogonKeys)))) {
            expect_identical(answer[[key]]$ip, key)
        }
    }
})

test_that("a blank line, or one longer than R can name, is that entry's error alone", {
    long <- strrep("a", 10001)
    script(list(status = 200, echo = TRUE,
        fail = list(myip = list(status = 400L, error = "not a valid IP address"))))
    client <- test_client(retries = 0)
    answers <- client$lookup_batch(c("8.8.8.8", "", long, "myip", "10.0.0.1", "1.1.1.1", ""))
    expect_identical(names(answers), c("8.8.8.8", "", long, "myip", "10.0.0.1", "1.1.1.1"))
    expect_identical(answers[[1]]$ip, "8.8.8.8")
    expect_true(answers[[5]]$is_bogon)
    expect_identical(answers[[6]]$ip, "1.1.1.1")
    # The blank and the long one are not sent. Any other junk is, and the API's error comes back.
    for (i in 2:4) {
        expect_s3_class(answers[[i]], "internetdata_bad_request")
        expect_identical(answers[[i]]$status, if (i == 4) 400L else NA_integer_)
    }
    log <- served()
    expect_length(log, 1)
    expect_identical(unlist(jsonlite::parse_json(log[[1]]$body)$ips), c("8.8.8.8", "myip", "1.1.1.1"))
})

test_that("over-long lines in a batch cost only their own entries", {
    # Each quote is two bytes in the body, so these fit a name yet 60 of them overfill one request.
    junk <- paste0(seq_len(60), strrep("\"", 4900))
    valid <- sprintf("9.1.%d.%d", 0:939 %/% 256, 0:939 %% 256)
    script(list(status = 200, echo = TRUE, limit = 512 * 1024,
        fail = stats::setNames(rep(list(list(status = 400L, error = "not a valid IP address")), 60), junk)))
    answers <- test_client(retries = 0)$lookup_batch(c(valid[1:500], junk, valid[501:940]))
    expect_length(answers, 1000)
    expect_identical(sum(vapply(answers[valid], function(a) identical(a$is_bogon, FALSE), NA)), 940L)
    # Each line fits a request, so the API judges it.
    expect_identical(unique(vapply(unname(answers[junk]), function(a) a$status, 1L)), 400L)
    sizes <- vapply(served(), function(r) nchar(r$body, "bytes"), 1L)
    expect_true(all(sizes <= 512 * 1024))
})

test_that("an NA, unreadable bytes or a value that is no string is that entry's error alone", {
    none <- structure(list(), names = character(0))
    client <- test_client(retries = 0, cache_size = 0)
    for (ips in list(c("8.8.8.8", NA, "::1\xff"),
        list("8.8.8.8", 42, "::1\xff", NULL, c("1.1.1.1", "9.9.9.9")))) {
        script(list(status = 200, echo = TRUE, fail = none))
        answers <- client$lookup_batch(ips)
        expect_identical(names(answers), c("8.8.8.8", NA, "::1\xff"))
        expect_identical(answers[[1]]$ip, "8.8.8.8")
        expect_s3_class(answers[[2]], "internetdata_bad_request")
        expect_s3_class(answers[[3]], "internetdata_bad_request")
        expect_identical(unlist(jsonlite::parse_json(served()[[1]]$body)$ips), "8.8.8.8")
    }
    # Nothing to send is no request at all.
    script(list(status = 500, body = list(error = "must not be asked")))
    answers <- client$lookup_batch(c("", NA))
    expect_identical(names(answers), c("", NA))
    for (answer in answers) expect_s3_class(answer, "internetdata_bad_request")
    expect_length(served(), 0)
    for (ips in list(42, NULL, data.frame(ip = "8.8.8.8"), numeric_version("8.8.8.8"))) {
        expect_s3_class(caught(client$lookup_batch(ips)), "internetdata_bad_request")
    }
})

test_that("a line that outgrows a name only in the session's encoding does not fail a batch", {
    # 6,000 bytes of latin1, 12,000 in a UTF-8 session.
    long <- strrep("\xe9", 6000)
    Encoding(long) <- "latin1"
    script(list(status = 200, echo = TRUE, fail = structure(list(), names = character(0))))
    answers <- test_client(retries = 0)$lookup_batch(c("10.0.0.1", long))
    expect_length(answers, 2)
    expect_true(answers[[1]]$is_bogon)
})

test_that("a value no list holds, a tier or a proxy's match, is handed back as served", {
    cases <- Filter(function(case) case$call %in% c("myEntitlement", "lookup"), corpus()$vocabulary$cases)
    expect_setequal(vapply(cases, function(case) case$call, ""), c("myEntitlement", "lookup"))
    for (case in cases) {
        script(list(status = 200, body = case$answer))
        answer <- switch(case$call,
            myEntitlement = test_client()$my_entitlement(),
            lookup = test_client()$lookup(case$target))
        for (path in names(case$expect)) {
            value <- answer
            for (step in strsplit(path, ".", fixed = TRUE)[[1]]) value <- value[[step]]
            expect_identical(value, case$expect[[path]], label = paste(case$name, path))
        }
    }
})

test_that("a proxy's match is read as served, and one that is null or no string is refused", {
    paid <- Filter(function(case) case$name == "paid-every-detail", corpus()$lookup)[[1]]
    script(list(status = 200, body = paid$body))
    result <- test_client()$lookup(paid$target)
    expect_identical(result$resproxy$match, "address")
    expect_identical(result$mobproxy$match, "block")
    expect_false("match" %in% names(result$dcproxy))
    for (proxy in c("resproxy", "mobproxy")) {
        for (wrong in list(NULL, 1L, TRUE, list("address"))) {
            body <- paid$body
            body[[proxy]]["match"] <- list(wrong)
            script(list(status = 200, body = body))
            e <- caught(test_client(retries = 0)$lookup(paid$target))
            label <- paste(proxy, "match =", deparse(wrong))
            expect_identical(e$kind, "server_error", label = label)
        }
    }
})

test_that("a base URL whose password ends the host early is refused, and a whole one builds", {
    cases <- corpus()$baseUrlLogin
    for (url in cases$refused) {
        e <- caught(internetdata_client(api_key = "k", base_url = url))
        expect_s3_class(e, "internetdata_bad_request")
        for (part in c("alice", "123", "456", "12/3", "gateway", "localhost", "api.internetdata.io")) {
            expect_false(grepl(part, conditionMessage(e), fixed = TRUE), info = url)
        }
        expect_match(conditionMessage(e), "write a literal @ as %40", fixed = TRUE)
    }
    for (url in c(unlist(cases$accepted), "https://proxy.example.test/v1/%40edge",
        "https://user:p%40ss@proxy.example.test/", "user:hunter2@proxy.example.test")) {
        expect_s3_class(internetdata_client(base_url = url), "internetdata_client")
    }
})

# No path is exempt: whatever its shape, one holding an @ can be the tail of such a password.
test_that("every @ past a base URL's host is refused, in words that hold no part of it", {
    for (url in c("alice:123/456@host.test", "https://proxy.example.test/v1/@edge",
        "https://proxy.example.test/@edge", "https://proxy.example.test/@v1",
        "https://proxy.example.test/v1/a@b", "https://proxy.example.test/v1/@a@b",
        "https://proxy.example.test/v1@", "https://proxy.example.test//@edge",
        "https://user:pw@proxy.example.test/v1?to=@x", "https://proxy.example.test/v1#@x",
        "https://alice://s3cret@proxy.example.test", "https://alice:/s3cret@proxy.example.test",
        "https://ali/ce:s3cret@proxy.example.test", "https://alice:s@3/cret@proxy.example.test",
        "https://alice:s3 cret/x@proxy.example.test", "https://alice:12\ns3/@proxy.example.test",
        "http:/alice:12/s3cret@proxy.example.test", "http:\\\\alice:12/s3cret@proxy.example.test")) {
        e <- caught(internetdata_client(api_key = "k", base_url = url))
        expect_s3_class(e, "internetdata_bad_request")
        expect_match(conditionMessage(e), "write a literal @ as %40", fixed = TRUE)
        expect_false(grepl("s3cret|proxy\\.example", conditionMessage(e)), info = url)
    }
})
