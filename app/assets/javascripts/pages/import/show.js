(function(){
  window.DABBLE.pages.Import_show = function(){

    // Files over the limit are refused before they reach the app, with an
    // error page that explains nothing, so say so here.
    $('input[type=file][data-max-bytes]').on('change', function(){
      var file = this.files && this.files[0];
      var limit = Number(this.getAttribute('data-max-bytes'));
      var tooBig = file && file.size > limit;
      this.setCustomValidity(tooBig ? 'This file is ' + Math.ceil(file.size / 1000000) + ' MB. Uploads can be up to ' + limit / 1000000 + ' MB.' : '');
      if (tooBig) this.reportValidity();
    });

    $('form').submit(function(){
      $(this).find('input[type=submit]').prop('disabled', true);
      $(this).find('input[type=submit]').addClass('disabled');
    });

  };

}());
