// Upload media as hex-encoded form data so binary bytes never travel inside a
// Multibyte-validated Seed string. Keeps the server upload handler simple and
// URL-encoded/form-CSRF compatible.
(function () {
  'use strict';
  var form = document.getElementById('media-upload-form');
  var fileInput = document.getElementById('media-file');
  var dataInput = document.getElementById('media-filedata');
  var nameInput = document.getElementById('media-filename');
  var status = document.getElementById('media-upload-status');
  if (!form || !fileInput || !dataInput || !nameInput) return;
  function msg(name, fallback) { return form.getAttribute('data-msg-' + name) || fallback; }
  var submitting = false;
  form.addEventListener('submit', function (event) {
    if (submitting) return;
    event.preventDefault();
    var file = fileInput.files && fileInput.files[0];
    if (!file) {
      if (status) status.textContent = msg('select', 'Select a file.');
      return;
    }
    if (file.size > 500000) {
      if (status) status.textContent = msg('too-large', 'File too large (maximum 500 KB).');
      return;
    }
    if (status) status.textContent = msg('sending', 'Uploading...');
    var reader = new FileReader();
    reader.onerror = function () { if (status) status.textContent = msg('read-failed', 'Failed to read the file.'); };
    reader.onload = function () {
      var bytes = new Uint8Array(reader.result);
      var hex = '';
      for (var i = 0; i < bytes.length; i++) {
        var h = bytes[i].toString(16);
        hex += h.length === 1 ? '0' + h : h;
      }
      dataInput.value = hex;
      nameInput.value = file.name;
      submitting = true;
      form.submit();
    };
    reader.readAsArrayBuffer(file);
  });
})();
