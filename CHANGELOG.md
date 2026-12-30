# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff.

## 1.0.1 - unreleased

### Features

- Re-pin the spec to 2026.12.02: a bogon's answer carries reverse_ip ([`dee67ea`](https://github.com/internetdata/sdk-r/commit/dee67eac755e50177bdbfb9b8d82a5f6d63f15f5))
- Read whether an address is an ISP proxy: is_ispproxy and ispproxy ([`e324992`](https://github.com/internetdata/sdk-r/commit/e324992f8ebc9a8091bc00cf4d711098240c6936))
- Answer a reserved address with is_place FALSE and an empty place ([`8e07aee`](https://github.com/internetdata/sdk-r/commit/8e07aeef1ed7d7d49511d97120f3c0f6c61ae846))
- Spec 2026.12.27.2: how a residential or mobile proxy matched ([`2403376`](https://github.com/internetdata/sdk-r/commit/2403376405862ce7ef300cbf9d8660eb14a7e02f))

### Fixes

- Keep over-long batch lines from failing the addresses sent with them ([`dd0a194`](https://github.com/internetdata/sdk-r/commit/dd0a194c30042d9109a924afef7623570fb01fe8))
- Give a blank line in a batch its own error, not fail the whole batch ([`df0be57`](https://github.com/internetdata/sdk-r/commit/df0be57b07e7ec795c8670113e5dfb2e5f980a98))
- Refuse a lookup of text that is no IP address ([`12bc153`](https://github.com/internetdata/sdk-r/commit/12bc153a76f6d98583e7be461cdc908dd0fb623c))
- Cache: one entry for every spelling of an IPv6 address ([`56ab1a4`](https://github.com/internetdata/sdk-r/commit/56ab1a4dbe3ef02a5c270c4258ffd0592fb9e6b3))
- Answer a zoned bogon under the address as you passed it ([`046d322`](https://github.com/internetdata/sdk-r/commit/046d322f24d8f97410f720926c6c7d530e757005))
- Read an IPv6 address ending in a single colon, such as `::1:`, as no address ([`cf69d33`](https://github.com/internetdata/sdk-r/commit/cf69d33b58e75e6006ab3db0e4d4b013ddcda682))
- Printing a client leaves out a login in its base URL ([`cced8a4`](https://github.com/internetdata/sdk-r/commit/cced8a4cea12f7ff61f1bed645c08ce2eb53bef5))
- Refuse a base URL whose password holds a raw /, ? or # ([`083f350`](https://github.com/internetdata/sdk-r/commit/083f350303a60773f7c9f599b3336157149d4996))
- Refuse every @ past the base URL's host ([`e64d44f`](https://github.com/internetdata/sdk-r/commit/e64d44fa81752f2852d04136aa3248ff9760b501))

## 1.0.0 - 2026-11-19

### Features

- Look up an address, a batch, your own address and your plan ([`b231e95`](https://github.com/internetdata/sdk-r/commit/b231e9542f66457d56883b3f68c53ae410430f39))
- Look up an AS and a domain ([`ccc60d4`](https://github.com/internetdata/sdk-r/commit/ccc60d410898f9b5874ef0a47c1e9c2b370532be))
