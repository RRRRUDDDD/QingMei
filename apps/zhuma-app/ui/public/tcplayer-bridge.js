// Minimal TCPlayer official bridge placeholder (owned by Worker D).
// Mounts Tencent Cloud TCPlayer + v_cube.license with zero DRM bypass.
window.ZhumaTcPlayerBridge = window.ZhumaTcPlayerBridge || {
  mount: function (_containerId, _configJson, _onProgress) {},
  setAudioOnly: function (_containerId, _audioOnly) {},
  seekRelative: function (_containerId, _deltaSecs) {},
  setPlaybackRate: function (_containerId, _rate) {},
  destroy: function (_containerId) {},
};
