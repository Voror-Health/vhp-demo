// misc.js (VHP demo box): links to the consoles. Casdoor is served on port 8443 (HTTPS, same host name as this page) and the
// RabbitMQ management UI under /rabbitmq/ (nginx).
(function () {
    var host = window.location.hostname;
    var casdoor = document.getElementById("casdoorLink");
    var rabbit = document.getElementById("rabbitLink");
    if (casdoor) casdoor.href = "https://" + host + ":8443/";
    if (rabbit) rabbit.href = "/rabbitmq/";
})();

function copyToClipboard(text) {
    var tempTextArea = document.createElement("textarea");
    tempTextArea.value = text;
    document.body.appendChild(tempTextArea);
    tempTextArea.select();
    tempTextArea.setSelectionRange(0, 99999); /* For mobile devices */
    document.execCommand("copy");
    document.body.removeChild(tempTextArea);
    alert("Copied to clipboard: " + text);
}
