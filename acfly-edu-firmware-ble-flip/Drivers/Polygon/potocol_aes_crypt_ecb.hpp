#ifndef POTOCAL_AES_CRYPY_ECB_H
#define POTOCAL_AES_CRYPY_ECB_H

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>


#define CAR_CRYPT_KEY      "polygonzoooooone"
#define CAR_CRYPT_KEY_LEN  16   


int Pot_Aes_Ecb_Data_len(int len);
int Pot_Aes_Ecb_Encrypt(uint8_t*input,int in_len,uint8_t*output);
int Pot_Aes_Ecb_Decrypt(uint8_t*input,int in_len,uint8_t*output);





#endif


