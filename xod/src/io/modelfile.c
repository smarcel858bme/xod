#include <stdlib.h>
#include <ctype.h> // isspace()
#include <stdio.h>
#include <string.h>
#include "modelfile.h"
#include "../core/model.h"


static int parse_list(const char *s, double *arr, int *n) {
    char * end;
    *n = 0;
    while(1) {
        double x = strtod(s, &end);
        if (end == s) break;
        if (*n == MODEL_MAX) {/* error handling */ return -1;}
        arr[(*n)++] = x;
        s = end;
    }
    while ( isspace((unsigned char)*s) ) s++;
    if (*s != '\0') return -1;
    return 0;
    return 0;
}

static char *trim(char *s) {
    while(isspace(*s)) {
        s++;
    }
    for(int i = ((int)strlen(s) - 1); i >= 0 && isspace(s[i]); i--) { s[i] = '\0'; }
    return s;
}

static int handle_key(const char *key, const char *value, model_coef *out) {
    if      (strcmp(key, "name") == 0)   {snprintf(out->name, sizeof(out->name), "%s", value);}
    else if (strcmp(key, "type") == 0)   {if(strcmp(value, "hw") != 0) {/* error handling */ return -1;}}
    else if (strcmp(key, "ts_s") == 0)   {if(strcmp(value, "1" ) != 0) {/* error handling */ return -1;}}// -> value must be "1"
    else if (strcmp(key, "sign") == 0)   {if(strcmp(value, "1" ) != 0) {/* error handling */ return -1;}}// -> value must be "1"
    else if (strcmp(key, "b")    == 0)   {return (parse_list(value, out->b, &out->nb));}
    else if (strcmp(key, "f")    == 0)   {return (parse_list(value, out->f, &out->nf));}
    else if (strcmp(key, "output_poly") == 0) {return (parse_list(value, out->poly, &out->np));}
    else { /* error handling */ return -1;}                              // -> unknown key: error
    return 0;
}

int modelfile_load(const char *path, model_coef *out) {
    FILE * fp;
    fp = fopen(path, "r");
    if( fp == NULL) {
        /* error handling */
        return -1;
    }
    char buffer[4096];
    memset(out, 0, sizeof(*out));
    while(fgets(buffer, sizeof(buffer), fp)) {
        char * line = trim(buffer);
        // cut at '#'
        char *hash = strchr(line, '#');
        if (hash) *hash = '\0';
        // empty line
        if(*line == '\0') continue;
        char * sep = strchr(line, '=');
        if (sep) {*sep = '\0';} else {fclose(fp); return -1;}
        char * key, * value; 
        key = trim(line);
        value = trim(sep+1);
        if (handle_key(key, value, out) < 0) { fclose(fp); return -1; }
    }
    fclose(fp);
    if (model_check(out) != 0) return -1;
    return 0;
}