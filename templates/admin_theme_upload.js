// Upload a stored ZIP theme package as hex form data (URL-encoded form/CSRF).
(function () {
  'use strict';
  var form = document.getElementById('theme-upload-form');
  var fileInput = document.getElementById('theme-file');
  var dataInput = document.getElementById('theme-filedata');
  var status = document.getElementById('theme-upload-status');
  if (!form || !fileInput || !dataInput) return;
  function msg(name, fallback) { return form.getAttribute('data-msg-' + name) || fallback; }
  var submitting = false;
  form.addEventListener('submit', function (event) {
    if (submitting) return;
    event.preventDefault();
    var file = fileInput.files && fileInput.files[0];
    if (!file) { if (status) status.textContent = msg('select', 'Select a ZIP file.'); return; }
    if (file.size > 262144) { if (status) status.textContent = msg('too-large', 'File too large (maximum 256 KB).'); return; }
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
      submitting = true;
      form.submit();
    };
    reader.readAsArrayBuffer(file);
  });
})();
