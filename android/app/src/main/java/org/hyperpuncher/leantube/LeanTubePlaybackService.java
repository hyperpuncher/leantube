package org.hyperpuncher.leantube;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.session.DefaultMediaNotificationProvider;
import androidx.media3.session.MediaSession;
import androidx.media3.session.MediaSessionService;

@OptIn(markerClass = UnstableApi.class)
public class LeanTubePlaybackService extends MediaSessionService {
	private static ExoPlayer sharedPlayer;
	private static int attachedActivities;
	private MediaSession mediaSession;

	public static synchronized void onActivityCreated() {
		attachedActivities++;
	}

	public static synchronized void onActivityDestroyed() {
		if (attachedActivities > 0) {
			attachedActivities--;
		}
	}

	public static synchronized boolean hasAttachedActivity() {
		return attachedActivities > 0;
	}

	public static synchronized ExoPlayer getOrCreatePlayer(Context context) {
		if (sharedPlayer != null) {
			return sharedPlayer;
		}
		Context app = context.getApplicationContext();
		DefaultRenderersFactory renderersFactory = new DefaultRenderersFactory(app)
			.setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
			.setEnableDecoderFallback(true);
		AudioAttributes audioAttributes = new AudioAttributes.Builder()
			.setUsage(C.USAGE_MEDIA)
			.setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
			.build();
		DefaultLoadControl loadControl = new DefaultLoadControl.Builder()
			.setBufferDurationsMs(15_000, 30_000, 500, 1_500)
			.build();
		sharedPlayer = new ExoPlayer.Builder(app, renderersFactory)
			.setLoadControl(loadControl)
			.setAudioAttributes(audioAttributes, true)
			.setHandleAudioBecomingNoisy(true)
			.setWakeMode(C.WAKE_MODE_NETWORK)
			.setSeekBackIncrementMs(10_000L)
			.setSeekForwardIncrementMs(10_000L)
			.setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS)
			.build();
		return sharedPlayer;
	}

	@Nullable
	public static synchronized ExoPlayer peekPlayer() {
		return sharedPlayer;
	}

	public static synchronized void releasePlayer() {
		if (sharedPlayer != null) {
			sharedPlayer.release();
			sharedPlayer = null;
		}
	}

	@Override
	public void onCreate() {
		super.onCreate();
		DefaultMediaNotificationProvider notificationProvider =
			new DefaultMediaNotificationProvider.Builder(this).build();
		notificationProvider.setSmallIcon(R.drawable.ic_notification);
		setMediaNotificationProvider(notificationProvider);
		ExoPlayer player = getOrCreatePlayer(this);
		Intent launch = new Intent(this, LeanTubeActivity.class);
		launch.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
		PendingIntent sessionActivity = PendingIntent.getActivity(
			this,
			0,
			launch,
			PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
		);
		mediaSession = new MediaSession.Builder(this, player)
			.setSessionActivity(sessionActivity)
			.build();
		addSession(mediaSession);
	}

	@Nullable
	@Override
	public MediaSession onGetSession(MediaSession.ControllerInfo controllerInfo) {
		return mediaSession;
	}

	@Override
	public void onDestroy() {
		if (mediaSession != null) {
			removeSession(mediaSession);
			mediaSession.release();
			mediaSession = null;
		}
		if (!hasAttachedActivity()) {
			releasePlayer();
			LeanTubeHttp.shutdown();
		}
		super.onDestroy();
	}
}
