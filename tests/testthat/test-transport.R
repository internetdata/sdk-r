# The transport baseline every SDK of this API keeps, measured at a local origin.

ok_answer <- list(status = 200, body = answer_body("8.8.8.8"))

test_that("every request names the SDK and sends the key only as a Bearer header", {
    script(ok_answer)
    test_client(api_key = "  key-1\n")$lookup("8.8.8.8")
    sent <- served()[[1]]
    expect_match(sent$headers[["User-Agent"]], "^internetdata-r/[0-9]+\\.[0-9]+\\.[0-9]+$")
    expect_identical(sent$headers[["Authorization"]], "Bearer key-1")
    expect_identical(sent$path, "/8.8.8.8")
    for (key in list(NULL, "", "   ", "\t")) {
        script(ok_answer)
        test_client(api_key = key)$my_ip()
        expect_null(served()[[1]]$headers[["Authorization"]])
    }
})

test_that("a key is the only Authorization sent beside a login in the base URL", {
    login <- sub("//", "//user:hunter2@", origin$url(), fixed = TRUE)
    calls <- list(
        function(client) client$lookup("8.8.8.8"),
        function(client) client$lookup_batch(c("8.8.8.8", "1.1.1.1")),
        function(client) client$my_ip(),
        function(client) client$my_entitlement(),
        function(client) client$lookup_asn(15169),
        function(client) client$lookup_domain("example.com"))
    # The Authorization of every request the six calls made of an API answering `answer`.
    sent <- function(key, answer) {
        script(answer)
        client <- internetdata_client(api_key = key, base_url = login, retries = 0, cache_size = 0)
        for (call in calls) caught(call(client))
        lapply(served(), function(r) {
            as.character(unlist(r$headers[grepl("^authorization", names(r$headers), ignore.case = TRUE)]))
        })
    }
    refusal <- list(status = 400, body = list(error = "no"))
    # A challenge is where curl would offer the login, which it holds back until asked.
    challenge <- list(status = 401, headers = list(`WWW-Authenticate` = "Basic realm=\"api\""),
        body = list(error = "no"))
    for (answer in list(refusal, challenge)) {
        requests <- sent("key-1", answer)
        expect_gte(length(requests), length(calls))
        for (authorization in requests) expect_identical(authorization, "Bearer key-1")
    }
    # Without a key the login still answers the challenge.
    basic <- paste("Basic", jsonlite::base64_enc(charToRaw("user:hunter2")))
    expect_true(basic %in% unlist(sent(NULL, challenge)))
})

test_that("a key holding a control character is refused where it is set", {
    for (key in c("key\r\nX-Injected: 1", "key\x01", "a\177b")) {
        expect_s3_class(caught(test_client(api_key = key)), "internetdata_bad_request")
    }
})

test_that("one to three trailing slashes on the base URL are dropped", {
    for (slashes in c("/", "//", "///")) {
        client <- internetdata_client(base_url = paste0(origin$url(), slashes), cache_size = 0)
        script(ok_answer, ok_answer, list(status = 200, echo = TRUE,
            fail = structure(list(), names = character(0))))
        client$lookup("8.8.8.8")
        client$my_ip()
        client$lookup_batch(c("8.8.8.8", "1.1.1.1"))
        expect_identical(vapply(served(), `[[`, "", "path"), c("/8.8.8.8", "/myip", "/batch"))
    }
})

test_that("a timeout, retry count or concurrency no call can use is refused where it is set", {
    bad <- list(-1, NaN, Inf, "1", "", TRUE, list(1), NA, 3e6)
    for (value in bad) {
        expect_s3_class(caught(test_client(timeout = value)), "internetdata_bad_request")
    }
    counts <- list(-1, NaN, 1.5, "word", "", list(1), NA, Inf)
    for (value in counts) {
        expect_s3_class(caught(test_client(retries = value)), "internetdata_bad_request")
        expect_s3_class(caught(test_client(concurrency = value)), "internetdata_bad_request")
    }
    expect_s3_class(caught(test_client(concurrency = 0)), "internetdata_bad_request")
    script(ok_answer)
    client <- test_client()
    client$lookup("8.8.8.8")
    # Per call, before a bogon, a cache hit or a bogon-only batch could answer without a request.
    for (value in bad) {
        expect_s3_class(caught(client$lookup("10.0.0.1", timeout = value)), "internetdata_bad_request")
        expect_s3_class(caught(client$lookup("8.8.8.8", timeout = value)), "internetdata_bad_request")
        expect_s3_class(caught(client$lookup_batch("10.0.0.1", timeout = value)),
            "internetdata_bad_request")
    }
    for (value in counts) {
        expect_s3_class(caught(client$lookup("10.0.0.1", retries = value)), "internetdata_bad_request")
        expect_s3_class(caught(client$lookup_batch("10.0.0.1", concurrency = value)),
            "internetdata_bad_request")
    }
    expect_s3_class(caught(client$lookup_batch("10.0.0.1", concurrency = 0)),
        "internetdata_bad_request")
    expect_length(served(), 1)
})

test_that("an attempt past its timeout is a retried network error", {
    # Timed against the clock, which a loaded check machine runs slow.
    skip_on_cran()
    # A socket that listens and never answers: the connection opens and no response comes.
    silent <- NULL
    for (port in sample(20000:40000, 20)) {
        silent <- tryCatch(serverSocket(port), error = function(e) NULL)
        if (!is.null(silent)) break
    }
    on.exit(close(silent))
    url <- paste0("http://127.0.0.1:", port)
    started <- Sys.time()
    e <- caught(internetdata_client(base_url = url, timeout = 0.2, retries = 1)$lookup("8.8.8.8"))
    took <- as.numeric(difftime(Sys.time(), started, units = "secs"))
    expect_s3_class(e, "internetdata_network")
    expect_true(e$retryable)
    expect_gt(took, 0.6)
    expect_lt(took, 3)
    e <- caught(internetdata_client(base_url = url)$lookup("8.8.8.8", timeout = 0.2, retries = 0))
    expect_s3_class(e, "internetdata_network")
    answer <- internetdata_client(base_url = url)$lookup_batch("8.8.8.8", timeout = 0.2, retries = 0)
    expect_s3_class(answer[["8.8.8.8"]], "internetdata_network")
})

test_that("retries follow the status: 5xx and a throttle three times, every other 4xx once", {
    sends <- function(answer) {
        script(answer)
        caught(test_client(cache_size = 0)$lookup("8.8.8.8"))
        length(served())
    }
    expect_identical(sends(list(status = 500, body = list(error = "x"))), 3L)
    expect_identical(sends(list(status = 404, body = list(rc = "NOT_FOUND"))), 1L)
    expect_identical(sends(list(status = 422, body = list(rc = "x"))), 1L)
    expect_identical(sends(list(status = 429, body = list(error = "cap"))), 1L)
    expect_identical(sends(list(status = 429, headers = list(`Retry-After` = "0"),
        body = list(error = "slow"))), 3L)
    expect_identical(sends(list(status = 503, headers = list(`Retry-After` = "0"))), 3L)
})

test_that("a Retry-After no parser should guess at is waited out on the backoff", {
    # Timed against the clock, which a loaded check machine runs slow.
    skip_on_cran()
    for (value in c("-1", "x", "tomorrow", "0x10", "1_0", "1e3", "+1", "1.5", "2147484",
        "9223372036854775807", "Mon, 31 Nov 2026 08:49:37 GMT")) {
        script(list(status = 429, headers = list(`Retry-After` = value), body = list(error = "slow")))
        started <- Sys.time()
        e <- caught(test_client(cache_size = 0)$lookup("8.8.8.8"))
        took <- as.numeric(difftime(Sys.time(), started, units = "secs"))
        expect_identical(e$kind, "rate_limited", label = value)
        expect_true(is.na(e$retry_after) || e$retry_after > 2147483, label = value)
        expect_length(served(), 3)
        expect_lt(took, 5)
    }
    script(list(status = 429, headers = list(`Retry-After` = "1"), body = list(error = "slow")))
    started <- Sys.time()
    caught(test_client(retries = 1, cache_size = 0)$lookup("8.8.8.8"))
    expect_gte(as.numeric(difftime(Sys.time(), started, units = "secs")), 1)
    expect_equal(internetdata:::parse_retry_after("Sun, 06 Nov 1994 08:49:37 GMT"), 0)
    expect_equal(internetdata:::parse_retry_after("Sunday, 06-Nov-94 08:49:37 GMT"), 0)
    expect_equal(internetdata:::parse_retry_after("Sun Nov  6 08:49:37 1994"), 0)
    expect_true(is.na(internetdata:::parse_retry_after("Sun, 06 Nov 1994 08:49:37 PST")))
})

test_that("a 2xx no call can read is a retried server_error carrying the status", {
    bodies <- list(
        list(raw = "<html>proxy</html>", headers = list(`Content-Type` = "text/html")),
        list(raw = "{\"ip\":\"8.8.8.8\",\"is_vp"), list(raw = ""), list(raw = "null"),
        list(raw = "[]"), list(raw = "{}"), list(body = answer_body(NULL)),
        list(body = answer_body("8.8.8.8", is_tor = "false")),
        list(body = answer_body(8))
    )
    for (b in bodies) {
        for (call in c("lookup", "my_ip", "lookup_batch")) {
            # A batch's entry that cannot be read is that address's error alone, sent once.
            if (call == "lookup_batch" && is.null(b$raw)) {
                script(list(status = 200, body = list(results = list(`8.8.8.8` = b$body),
                    errors = structure(list(), names = character(0)))))
            } else {
                script(c(list(status = 200), b))
            }
            client <- test_client(cache_size = 0)
            e <- caught(switch(call,
                lookup = client$lookup("8.8.8.8"),
                my_ip = client$my_ip(),
                lookup_batch = {
                    r <- client$lookup_batch("8.8.8.8")
                    if (inherits(r[[1]], "internetdata_error")) stop(r[[1]])
                }))
            label <- paste(call, if (is.null(b$raw)) "member" else b$raw)
            expect_s3_class(e, "internetdata_server_error")
            expect_identical(e$status, 200L, label = label)
            expect_length(served(), if (call == "lookup_batch" && is.null(b$raw)) 1 else 3)
        }
    }
})

test_that("a keyless answer without the paid flags, asn$type, company or abuse is read, as a lookup, my_ip and a batch entry", {
    lean <- answer_body("8.8.8.8")
    expect_false(any(paid_flags %in% names(lean)))
    expect_false(any(names(paid_objects) %in% names(lean)))
    expect_false("type" %in% names(lean$asn))
    for (call in c("lookup", "my_ip", "lookup_batch")) {
        if (call == "lookup_batch") {
            script(list(status = 200, body = list(results = list(`8.8.8.8` = lean),
                errors = structure(list(), names = character(0)))))
        } else {
            script(list(status = 200, body = lean))
        }
        client <- test_client(cache_size = 0)
        result <- switch(call,
            lookup = client$lookup("8.8.8.8"),
            my_ip = client$my_ip(),
            lookup_batch = client$lookup_batch("8.8.8.8")[["8.8.8.8"]])
        expect_false(inherits(result, "internetdata_error"), label = call)
        expect_identical(names(result), names(lean), label = call)
        expect_false(any(paid_flags %in% names(result)), label = call)
        expect_null(result$asn$type, label = call)
        expect_null(result$company, label = call)
        expect_null(result$abuse, label = call)
        expect_identical(result$asn$asn, 15169L, label = call)
        expect_length(served(), 1)
    }
    # A paid answer carries them, and they come back as served.
    paid <- answer_body("8.8.8.8")
    paid[paid_flags] <- FALSE
    paid$asn$type <- "hosting"
    paid[names(paid_objects)] <- paid_objects
    script(list(status = 200, body = paid))
    result <- test_client(cache_size = 0)$lookup("8.8.8.8")
    for (flag in paid_flags) expect_false(result[[flag]], label = flag)
    expect_identical(result$asn$type, "hosting")
    expect_identical(result$company, paid_objects$company)
    expect_identical(result$abuse, paid_objects$abuse)
})

test_that("a domain's hosting rows are read without asn$type", {
    case <- Filter(function(c) c$name == "domain-paid-answer", corpus()$lookup)[[1]]
    body <- case$body
    expect_gt(length(body$hosting), 0)
    for (i in seq_along(body$hosting)) body$hosting[[i]]$asn$type <- NULL
    script(list(status = 200, body = body))
    result <- test_client()$lookup_domain(case$target)
    expect_length(result$hosting, length(body$hosting))
    for (row in result$hosting) expect_false("type" %in% names(row$asn))
    body$hosting[[1]]$asn["type"] <- list(1L)
    script(list(status = 200, body = body))
    expect_s3_class(caught(test_client(retries = 0)$lookup_domain(case$target)),
        "internetdata_server_error")
})

test_that("a paid flag or asn$type that is present and null or of the wrong type is still refused", {
    refused <- function(body, call) {
        if (call == "lookup") {
            script(list(status = 200, body = body))
            caught(test_client(retries = 0, cache_size = 0)$lookup("8.8.8.8"))
        } else {
            script(list(status = 200, body = list(results = list(`8.8.8.8` = body),
                errors = structure(list(), names = character(0)))))
            r <- test_client(retries = 0, cache_size = 0)$lookup_batch("8.8.8.8")[["8.8.8.8"]]
            if (inherits(r, "internetdata_error")) r else NULL
        }
    }
    for (call in c("lookup", "lookup_batch")) {
        for (flag in paid_flags) {
            for (bad in list("yes", NULL, 1L, list())) {
                body <- answer_body("8.8.8.8")
                body[flag] <- list(bad)
                e <- refused(body, call)
                expect_s3_class(e, "internetdata_server_error")
                expect_identical(e$status, 200L, label = paste(call, flag, deparse(bad)))
                expect_match(conditionMessage(e), paste0("$", flag, " is "), fixed = TRUE,
                    label = paste(call, flag, deparse(bad)))
            }
        }
        for (bad in list(NULL, 1L, TRUE, list())) {
            body <- answer_body("8.8.8.8")
            body$asn["type"] <- list(bad)
            e <- refused(body, call)
            expect_s3_class(e, "internetdata_server_error")
            expect_identical(e$status, 200L, label = paste(call, "asn$type", deparse(bad)))
            expect_match(conditionMessage(e), "$asn$type is ", fixed = TRUE,
                label = paste(call, "asn$type", deparse(bad)))
        }
    }
})

test_that("company and abuse that are present and null, of the wrong type or missing their own members are still refused", {
    refused <- function(body, call) {
        if (call == "lookup") {
            script(list(status = 200, body = body))
            caught(test_client(retries = 0, cache_size = 0)$lookup("8.8.8.8"))
        } else {
            script(list(status = 200, body = list(results = list(`8.8.8.8` = body),
                errors = structure(list(), names = character(0)))))
            r <- test_client(retries = 0, cache_size = 0)$lookup_batch("8.8.8.8")[["8.8.8.8"]]
            if (inherits(r, "internetdata_error")) r else NULL
        }
    }
    own_members <- list(company = c("name", "domain"), abuse = "email")
    for (call in c("lookup", "lookup_batch")) {
        for (object in names(paid_objects)) {
            for (bad in list(NULL, "x", 1L, TRUE, list())) {
                body <- answer_body("8.8.8.8")
                body[object] <- list(bad)
                e <- refused(body, call)
                label <- paste(call, object, deparse(bad))
                expect_s3_class(e, "internetdata_server_error")
                expect_identical(e$status, 200L, label = label)
                expect_match(conditionMessage(e), paste0("$", object, " is "), fixed = TRUE,
                    label = label)
            }
            # A present object still has its own required members.
            for (member in own_members[[object]]) {
                body <- answer_body("8.8.8.8")
                body[[object]] <- paid_objects[[object]]
                body[[object]][[member]] <- NULL
                e <- refused(body, call)
                label <- paste(call, object, "without", member)
                expect_s3_class(e, "internetdata_server_error")
                expect_match(conditionMessage(e), paste0("$", object, " has no ", member),
                    fixed = TRUE, label = label)
            }
        }
    }
})

test_that("a 4xx whose body is not the API's is classified by its status and sent once", {
    for (case in list(list(401, "unauthorized"), list(403, "forbidden"), list(429, "quota_exceeded"),
        list(400, "bad_request"))) {
        for (type in c("text/html", "application/json")) {
            script(list(status = case[[1]], raw = if (case[[1]] == 403) "" else "<html>no</html>",
                headers = list(`Content-Type` = type)))
            e <- caught(test_client(cache_size = 0)$lookup("8.8.8.8"))
            expect_identical(e$kind, case[[2]])
            expect_identical(e$status, as.integer(case[[1]]))
            expect_length(served(), 1)
        }
    }
})

test_that("a date-time member is held to RFC 3339 and a malformed one is refused", {
    plan <- Filter(function(c) c$name == "entitlement-plan-name", corpus()$vocabulary$cases)[[1]]$answer
    answer <- function(at) {
        plan$usage$window_start <- at
        list(status = 200, body = plan)
    }
    script(answer("2026-09-02T10:00:00Z"))
    expect_identical(test_client()$my_entitlement()$usage$window_start, "2026-09-02T10:00:00Z")
    for (bad in c("x", "tomorrow", "monday", "2026-02-30T10:00:00Z", "2026-09-02", "2026-09-02T10:00:00Z\n",
        "٢026-09-02T10:00:00Z", "2026-9-2T10:00:00Z", "")) {
        script(answer(bad))
        e <- caught(test_client(retries = 0)$my_entitlement())
        expect_s3_class(e, "internetdata_server_error")
    }
    is_d <- internetdata:::is_date
    expect_true(is_d("2026-09-02"))
    for (bad in c("2026-02-30", "2026-9-2", "2026-09-02\n", "٢026-09-02", "2026-09-02T10:00:00Z")) {
        expect_false(is_d(bad), label = bad)
    }
    is_dt <- internetdata:::is_date_time
    expect_true(is_dt("2026-09-02T10:00:00Z"))
    expect_true(is_dt("2026-09-02t10:00:00z"))
    expect_true(is_dt("2026-09-02T10:00:00.5+05:30"))
    for (bad in c("2026-09-02T24:00:00Z", "2026-09-02T10:00:00", "2026-09-02", "2026-09-02T10:00Z",
        "2026-09-02T10:00:00+05", "2026-09-02T10:00:00Z\n", "2026-02-30T10:00:00Z")) {
        expect_false(is_dt(bad), label = bad)
    }
})

test_that("a batch keeps at most `concurrency` chunks in flight, per client and per call", {
    # Timed against the clock, which a loaded check machine runs slow.
    skip_on_cran()
    peak <- function(client, ...) {
        empty <- structure(list(), names = character(0))
        script(list(status = 200, body = list(results = empty, errors = empty), delay = 0.5))
        client$lookup_batch(sprintf("9.0.%d.%d", 0:5999 %/% 250, 0:5999 %% 250 + 1), ...)
        expect_length(served(), 6)
        peak_in_flight()
    }
    expect_identical(peak(test_client(cache_size = 0, retries = 0)), 6)
    expect_identical(peak(test_client(cache_size = 0, retries = 0, concurrency = 4)), 4)
    expect_identical(peak(test_client(cache_size = 0, retries = 0), concurrency = 2), 2)
    expect_identical(peak(test_client(cache_size = 0, retries = 0, concurrency = 3),
        concurrency = 1), 1)
})

test_that("answers are cached per client and errors never are", {
    script(ok_answer)
    client <- test_client()
    client$lookup("8.8.8.8")
    client$lookup("8.8.8.8")
    expect_length(served(), 1)
    test_client()$lookup("8.8.8.8")
    expect_length(served(), 2)
    script(list(status = 400, body = list(error = "no")))
    client <- test_client()
    caught(client$lookup("8.8.8.8"))
    caught(client$lookup("8.8.8.8"))
    expect_length(served(), 2)
    script(ok_answer)
    client <- test_client(cache_size = 1)
    client$lookup("8.8.8.8")
    client$lookup("1.1.1.1")
    client$lookup("8.8.8.8")
    expect_length(served(), 3)
})

test_that("printing a client shows neither a login in its base URL nor its key", {
    for (url in c("https://user:hunter2@proxy.example.test/v1", "http://hunter2@127.0.0.1:9",
        "HTTPS://user:hun@hunter2@proxy.example.test", "user:hunter2@proxy.example.test")) {
        client <- internetdata_client(api_key = "sk_hidden", base_url = url)
        out <- paste(capture.output(print(client)), collapse = "\n")
        expect_false(grepl("hunter2|hun@|sk_hidden|@", out), info = url)
        expect_match(out, "(with an API key)", fixed = TRUE)
    }
    expect_output(print(internetdata_client(base_url = "https://user:pw@proxy.example.test/v1/%40edge")),
        "<internetdata_client> https://proxy.example.test/v1/%40edge (no API key)", fixed = TRUE)
})

