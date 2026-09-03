# Evidence Corpus

This directory publishes the source bytes needed to reproduce or extend the
ADCMT 7470 interface analysis. The archives contain unchanged acquisition
files. Their public manifests contain SHA-256 identities and sanitized
acquisition context; local absolute paths and orchestration logs are not
included.

## Logic-analyzer captures

The complete inventory contains 397 acquisitions with a logical size of
81,734,613,436 bytes. ZIP compression reduces the repository payload to about
104 MB because long idle intervals dominate the sampled streams.

The evidence status is deliberately split:

- 179 captures belong to the canonical timing selection recorded by the
  internal `adcmt7470-wire-timing-source-manifest-v1` source index;
- 218 supplemental captures are preserved for independent investigation but
  are not promoted to canonical timing evidence merely by being published;
- an entry marked `EXCLUDED` records the reason supplied by the timing
  selection, such as an incomplete acquisition or duplicate parent hash.

The corpus-level index is
[`manifests/CAPTURE_CORPUS_MANIFEST.json`](manifests/CAPTURE_CORPUS_MANIFEST.json).
Every archive also contains its own `CAPTURE_PACKAGE_MANIFEST.json`; searchable
copies are kept in [`manifests/`](manifests/).

| Archive | Captures | Logical bytes | ZIP bytes | SHA-256 |
|---|---:|---:|---:|---|
| `adcmt7470-raw-captures-v1-legacy-dsl.zip` | 7 | 40,770,108 | 567,498 | `732E5B7DE0A3005297AD4B1DCB5DF1C35F1B0EC11001CBD2254425FC6F4E0683` |
| `adcmt7470-raw-captures-v1-live-2026-08-29.zip` | 170 | 32,843,792,640 | 32,421,057 | `0444D30612C667F7A74582B758A9B4F77172FF9049B934D3D7D7F8608978C0B6` |
| `adcmt7470-raw-captures-v1-live-2026-08-31.zip` | 2 | 5,000,000,512 | 14,712,338 | `902F2432CC5DE68ABCAFF1D3C2A5C428902E70B80A58E6E7EDB8BD1412EAF36A` |
| `adcmt7470-raw-captures-v1-supplemental-live-2026-08-29.zip` | 56 | 7,993,764,480 | 7,818,532 | `30FA6F4C8D75CEA9EF5E62B75C623F03A68D8A86185330A38612671FED5C1527` |
| `adcmt7470-raw-captures-v1-supplemental-live-2026-08-31.zip` | 1 | 1,500,000,256 | 1,631,788 | `026D3E3795946D886610318DECA23F4D254ABE8D3A2FB2848BFC749461AE1C06` |
| `adcmt7470-raw-captures-v1-supplemental-live-2026-09-01.zip` | 7 | 4,562,501,120 | 17,671,594 | `0E0ABF1BC7035DED9BD9890DF611AD393B2E654DCAE8FD742FF73B1846A926E7` |
| `adcmt7470-raw-captures-v1-supplemental-live-2026-09-02.zip` | 154 | 29,793,784,320 | 29,247,622 | `439EC18F166076A28CC618009AE9FB5168069F884D6AD9D9A47BF5F356956F7E` |

The seven legacy `.dsl` files are native DSView v3 ZIP containers with one
bitstream per channel. The headless `.raw` files use
`dreamsourcelab_la_cross_data_v1`: each storage group contains one
little-endian `uint64` per captured physical channel, ordered by ascending
channel number; every word represents 64 consecutive samples, least
significant bit first. Sample rate, channel list, signal mapping when known,
threshold, capture status, and source hash are recorded per acquisition.

Use [`../tools/evidence/extract_cross_data_edges.py`](../tools/evidence/extract_cross_data_edges.py)
to convert the headless format into edge CSV files without materializing one
row per sample.

## U17 binary evidence

`adcmt7470-u17-binary-evidence-v1.zip` contains:

- the unchanged 524,288-byte M29W400B U17 dump;
- a deterministic 16-bit byte-swapped analysis view;
- the extracted 37,337-byte XCS30XL Express configuration payload;
- `U17_BINARY_PACKAGE_MANIFEST.json` with acquisition and derivation metadata.

The archive SHA-256 is
`5BE1149456567160AFFBF9C53FDFF8A90AFA8A582BB403744AD93971448CC512`.
The raw dump SHA-256 is
`9F3C193CE15F4B6ADB0E76035D74130CCB65EE0252F3C7B36825C1EF947A0696`.

The dump was read from the desoldered device with XGecu T76 read verification.
There is no independent second acquisition. It predates a later instrument
`INT CAL` operation, so persistent calibration data may differ from the
current physical instrument. The dump is not the complete self-contained
firmware: reachable code calls routines below its available runtime range.

See [U17 Firmware Analysis](../docs/U17_FIRMWARE_ANALYSIS.md) and the current
machine contracts in [`../machine/`](../machine/).

## Verification

[`manifests/EVIDENCE_RELEASE_MANIFEST.json`](manifests/EVIDENCE_RELEASE_MANIFEST.json)
binds every archive filename, size, and SHA-256. The root
`PUBLIC_RELEASE_MANIFEST.json` independently binds every repository file.

On PowerShell, verify one package with:

```powershell
Get-FileHash -Algorithm SHA256 evidence/archives/adcmt7470-u17-binary-evidence-v1.zip
```

Archive presence is evidence availability, not proof of any interpretation.
Current claims retain the evidence statuses and open boundaries stated in the
specifications and machine contracts.
