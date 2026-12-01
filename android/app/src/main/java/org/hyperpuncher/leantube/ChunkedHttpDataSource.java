package org.hyperpuncher.leantube;

import android.net.Uri;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.TransferListener;
import java.io.IOException;
import java.util.List;
import java.util.Map;

// Splits open-ended HTTP reads into bounded Range requests (2 MiB) so YouTube's
// CDN does not throttle progressive adaptive streams to sub-realtime bitrates.
@OptIn(markerClass = UnstableApi.class)
final class ChunkedHttpDataSource implements DataSource {
	private static final long CHUNK_BYTES = 2L * 1024L * 1024L;

	static final class Factory implements DataSource.Factory {
		private final HttpDataSource.Factory upstreamFactory;

		Factory(HttpDataSource.Factory upstreamFactory) {
			this.upstreamFactory = upstreamFactory;
		}

		@Override
		public DataSource createDataSource() {
			return new ChunkedHttpDataSource(upstreamFactory.createDataSource());
		}
	}

	private final HttpDataSource upstream;
	@Nullable private DataSpec originalSpec;
	private long nextPosition;
	private long remaining;
	private long totalLength;
	private boolean chunkOpen;

	private ChunkedHttpDataSource(HttpDataSource upstream) {
		this.upstream = upstream;
	}

	@Override
	public void addTransferListener(TransferListener transferListener) {
		upstream.addTransferListener(transferListener);
	}

	@Override
	public long open(DataSpec dataSpec) throws IOException {
		close();
		originalSpec = dataSpec;
		nextPosition = dataSpec.position;
		remaining = dataSpec.length;
		totalLength = C.LENGTH_UNSET;
		openNextChunk();
		return remaining;
	}

	@Override
	public int read(byte[] buffer, int offset, int length) throws IOException {
		if (length == 0) {
			return 0;
		}
		if (remaining == 0) {
			return C.RESULT_END_OF_INPUT;
		}
		while (true) {
			if (!chunkOpen) {
				if (!openNextChunk()) {
					return C.RESULT_END_OF_INPUT;
				}
			}
			int read = upstream.read(buffer, offset, length);
			if (read > 0) {
				nextPosition += read;
				if (remaining != C.LENGTH_UNSET) {
					remaining -= read;
				}
				return read;
			}
			// Reached end of the current bounded chunk; advance to the next chunk if more remains.
			closeChunk();
			if (remaining == 0) {
				return C.RESULT_END_OF_INPUT;
			}
			if (totalLength != C.LENGTH_UNSET && nextPosition >= totalLength) {
				remaining = 0;
				return C.RESULT_END_OF_INPUT;
			}
		}
	}

	@Nullable
	@Override
	public Uri getUri() {
		return upstream.getUri();
	}

	@Override
	public Map<String, List<String>> getResponseHeaders() {
		return upstream.getResponseHeaders();
	}

	@Override
	public void close() throws IOException {
		closeChunk();
		originalSpec = null;
		nextPosition = 0;
		remaining = 0;
		totalLength = C.LENGTH_UNSET;
	}

	private boolean openNextChunk() throws IOException {
		if (originalSpec == null) {
			return false;
		}
		if (totalLength != C.LENGTH_UNSET && nextPosition >= totalLength) {
			remaining = 0;
			return false;
		}
		long chunkLength;
		if (remaining == C.LENGTH_UNSET) {
			chunkLength = CHUNK_BYTES;
		} else if (remaining <= 0) {
			return false;
		} else {
			chunkLength = Math.min(remaining, CHUNK_BYTES);
		}
		if (totalLength != C.LENGTH_UNSET) {
			chunkLength = Math.min(chunkLength, totalLength - nextPosition);
			if (chunkLength <= 0) {
				remaining = 0;
				return false;
			}
		}

		DataSpec chunkSpec = originalSpec.buildUpon()
			.setPosition(nextPosition)
			.setLength(chunkLength)
			.build();
		long opened = upstream.open(chunkSpec);
		chunkOpen = true;

		if (totalLength == C.LENGTH_UNSET) {
			long parsedTotal = parseContentRangeTotal(upstream.getResponseHeaders());
			if (parsedTotal != C.LENGTH_UNSET) {
				totalLength = parsedTotal;
				if (remaining == C.LENGTH_UNSET) {
					remaining = Math.max(0L, totalLength - nextPosition);
				}
			} else if (opened != C.LENGTH_UNSET && opened < chunkLength) {
				// Server returned fewer bytes than requested without Content-Range (end of stream).
				totalLength = nextPosition + opened;
				if (remaining == C.LENGTH_UNSET) {
					remaining = opened;
				}
			}
		}
		return true;
	}

	private void closeChunk() throws IOException {
		if (chunkOpen) {
			chunkOpen = false;
			upstream.close();
		}
	}

	private static long parseContentRangeTotal(Map<String, List<String>> headers) {
		if (headers == null) {
			return C.LENGTH_UNSET;
		}
		for (Map.Entry<String, List<String>> entry : headers.entrySet()) {
			if (!"Content-Range".equalsIgnoreCase(entry.getKey())) {
				continue;
			}
			List<String> values = entry.getValue();
			if (values == null || values.isEmpty()) {
				continue;
			}
			String value = values.get(0);
			if (value == null) {
				continue;
			}
			int slash = value.lastIndexOf('/');
			if (slash < 0 || slash + 1 >= value.length()) {
				continue;
			}
			String totalStr = value.substring(slash + 1).trim();
			if ("*".equals(totalStr)) {
				continue;
			}
			try {
				long parsed = Long.parseLong(totalStr);
				if (parsed > 0) {
					return parsed;
				}
			} catch (NumberFormatException ignored) {
			}
		}
		return C.LENGTH_UNSET;
	}
}
