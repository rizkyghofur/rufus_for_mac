// SPDX-License-Identifier: GPL-3.0-or-later
// Process a private copy of the selected edition's registry hives on macOS.
// All integer and UTF-16 data is little endian on both supported architectures.
#include "config.h"
#include <err.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <hivex.h>
#include "types.h"
#include "volume.h"
#include "dir.h"
#include "unistr.h"

typedef hive_node_h Node;
static hive_h *h;
static int checking;

static void regular(const char *path) {
    struct stat st;
    if (lstat(path,&st) || !S_ISREG(st.st_mode) || st.st_nlink != 1)
        errx(1,"Expected a private regular file");
}

static Node child(Node parent, const char *name, int create) {
    Node n = hivex_node_get_child(h,parent,name);
    if (!n && create && !checking) n = hivex_node_add_child(h,parent,name);
    if (!n) errx(1,"Invalid or missing registry key %s",name);
    return n;
}

static void value(Node n, char *name, hive_type type, void *data, size_t len) {
    if (checking) {
        hive_value_h v = hivex_node_get_value(h,n,name);
        hive_type t;
        size_t size;
        char *p = v ? hivex_value_value(h,v,&t,&size) : NULL;
        if (!p || t != type || size != len || memcmp(data,p,len))
            errx(1,"Registry verification failed for %s",name);
        free(p);
    } else {
        hive_set_value v = {name,type,len,data};
        if (hivex_node_set_value(h,n,&v,0)) err(1,"Registry write %s",name);
    }
}

static void dword(Node n, char *name, uint32_t data) {
    value(n,name,hive_t_dword,&data,sizeof data);
}

static void text(Node n, char *key, const char *ascii, int multi) {
    uint16_t buf[128] = {0};
    size_t len = strlen(ascii);
    if (len+2 > 128) errx(1,"Invalid boot string");
    for (size_t i=0; i<len; i++) buf[i] = ascii[i];
    value(n,key,multi ? hive_t_multiple_strings : hive_t_string,buf,2*(len+1+multi));
}

static Node object(Node objects, const char *guid, uint32_t type) {
    Node n = child(objects,guid,1);
    dword(child(n,"Description",1),"Type",type);
    Node old = hivex_node_get_child(h,n,"Elements");
    if (old && !checking && hivex_node_delete_child(h,old)) err(1,"Reset BCD elements");
    return child(n,"Elements",1);
}

static void element(Node obj, const char *code, const char *s) {
    text(child(obj,code,1),"Element",s,code[1]=='4');
}

static void device(Node obj, const char *code, const char *hex) {
    unsigned char data[88];
    if (strlen(hex)!=176 || strspn(hex,"0123456789abcdef")!=176) errx(1,"Invalid BCD device");
    for (int i=0;i<88;i++) sscanf(hex+2*i,"%2hhx",&data[i]);
    value(child(obj,code,1),"Element",hive_t_binary,data,sizeof data);
}

static void boot(Node root, int uefi, const char *esp, const char *os) {
    const char *loader = "{836cedb2-8552-48e4-ad62-2d409470fd54}";
    Node desc = child(root,"Description",1);
    text(desc,"KeyName","BCD00000000",0);
    dword(desc,"System",1);
    Node objects = child(root,"Objects",0);
    Node mgr = object(objects,"{9dea862c-5cdd-4e70-acc1-f32b344d4795}",0x10100002);
    device(mgr,"11000001",esp);
    element(mgr,"12000002",uefi ? "\\EFI\\Microsoft\\Boot\\bootmgfw.efi" : "\\bootmgr");
    element(mgr,"12000004","Windows Boot Manager");
    element(mgr,"12000005","en-US");
    element(mgr,"23000003",loader);
    element(mgr,"24000001",loader);
    uint64_t timeout = 0;
    value(child(mgr,"25000004",1),"Element",hive_t_binary,&timeout,8);
    Node win = object(objects,loader,0x10200003);
    device(win,"11000001",os);
    device(win,"21000001",os);
    element(win,"12000002",uefi ? "\\Windows\\system32\\winload.efi" : "\\Windows\\system32\\winload.exe");
    element(win,"12000004","Windows To Go");
    element(win,"12000005","en-US");
    element(win,"22000002","\\Windows");
    const char *settings = "{6efb52bf-1766-41db-a6b3-0ee5eff72bd7}";
    if (hivex_node_get_child(h,objects,settings)) element(win,"14000006",settings);
}

static void portable(Node root, int offline, int sMode) {
    Node select = child(root,"Select",0);
    hive_value_h def = hivex_node_get_value(h,select,"Default");
    int index = def ? hivex_value_dword(h,def) : -1;
    if (index<1 || index>999) errx(1,"Invalid default Windows control set");
    char name[20];
    snprintf(name,sizeof name,"ControlSet%03d",index);
    Node set = child(root,name,0), control = child(set,"Control",0);
    dword(control,"PortableOperatingSystem",1);
    if (offline) {
        Node driver = child(child(set,"Services",0),"partmgr",0);
        dword(child(driver,"Parameters",1),"SanPolicy",4);
    }
    if (sMode) dword(child(child(control,"CI",1),"Policy",1),"SkuPolicyRequired",1);
}

// ntfscp writes files but cannot create the optional Panther directory.
static void panther(const char *path) {
    ntfs_volume *vol = ntfs_mount(path,NTFS_MNT_NONE);
    if (!vol) err(1,"Open Windows partition");
    ntfs_inode *win = ntfs_pathname_to_inode(vol,NULL,"/Windows");
    if (!win) err(1,"Missing Windows directory");
    ntfs_inode *dir = ntfs_pathname_to_inode(vol,NULL,"/Windows/Panther");
    if (!dir) {
        ntfschar *name = NULL;
        int len = ntfs_mbstoucs("Panther",&name);
        if (len != 7) errx(1,"Invalid name");
        dir = ntfs_create(win,const_cpu_to_le32(0),name,len,S_IFDIR);
        free(name);
    }
    if (!dir || !(dir->mrec->flags & MFT_RECORD_IS_DIRECTORY) ||
        ntfs_inode_close(dir) || ntfs_inode_close(win) || ntfs_umount(vol,0))
        err(1,"Prepare Windows/Panther");
}

int main(int argc,char **argv) {
    if (argc<3) return 2;
    regular(argv[2]);
    if (argc==3 && !strcmp(argv[1],"panther")) { panther(argv[2]); return 0; }
    int bcd = argc==7 && !strcmp(argv[1],"bcd");
    int system = argc==6 && !strcmp(argv[1],"system");
    if (!bcd && !system) return 2;
    struct stat st;
    if (lstat(argv[3],&st)==0) errx(1,"Output already exists");
    // Reopen the committed hive read-only and verify every generated value.
    for (checking=0;checking<=1;checking++) {
        h = hivex_open(argv[2+checking],checking ? 0 : HIVEX_OPEN_WRITE);
        if (!h || !hivex_root(h)) err(1,"Open registry");
        if (bcd) boot(hivex_root(h),!strcmp(argv[4],"uefi"),argv[5],argv[6]);
        else portable(hivex_root(h),atoi(argv[4]),atoi(argv[5]));
        if (!checking && hivex_commit(h,argv[3],0)) err(1,"Commit registry");
        if (hivex_close(h)) err(1,"Close registry");
    }
    return 0;
}
